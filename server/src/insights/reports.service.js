// Reports builder (F20): staff choose a dataset, columns, filters, a sort and optionally one grouping, then run it as JSON or
// CSV, or save the definition to run again. Only the columns listed in DATASETS can be asked for: none holds a name, phone,
// address, bank or identity number. A definition is checked against its dataset before anything is read.
//   report_defs/{rpt_…} = { rptId, name, definition, createdBy, updatedBy, createdAt, updatedAt }
// Reading: one filter (an equality on a stored field, else a date range) goes to Firestore; the rest is applied to what comes
// back (at most MAX_SCAN documents). When that cap is reached the result says `truncated: true` — narrow the filters.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { toCsv } = require('../lib/csv');
const { dto } = require('../security/dto');
const { newId, ID, istDate } = require('../loans/common');

const MAX_SCAN = 5000;
const ts = (v) => (v?.toDate ? v.toDate() : v instanceof Date ? v : null);
const day = (v) => { const d = ts(v); return d ? istDate(d) : null; };
const f = (type, label, extra = {}) => ({ type, label, ...extra });
// native: the field is stored at the top level under its own name, so Firestore can filter on it.
const stored = (type, label) => f(type, label, { native: true });

const DATASETS = {
  loans: {
    label: 'Loans', collection: 'loans', exclude: (d) => !!d.deletedAt,
    fields: {
      loanId: stored('string', 'Loan'), customerId: f('string', 'Customer ID', { get: (d) => d.uid }), status: stored('string', 'Status'), product: f('string', 'Product', { get: (d) => d.product?.title }),
      principalPaise: f('money', 'Principal', { get: (d) => d.terms?.principalPaise }), tenureMonths: f('number', 'Tenure (months)', { get: (d) => d.terms?.tenureMonths }),
      frequency: f('string', 'Frequency', { get: (d) => d.terms?.frequency }), flatRateBps: f('number', 'Rate (bps)', { get: (d) => d.terms?.flatRateBps }),
      outstandingPaise: f('money', 'Outstanding', { get: (d) => d.summary?.outstandingPaise }), paidPaise: f('money', 'Paid', { get: (d) => d.summary?.paidPaise }),
      overdue: f('boolean', 'Overdue', { get: (d) => d.summary?.overdue }), nextDueDate: f('date', 'Next due', { get: (d) => d.summary?.nextDueDate ?? null }),
      agentId: f('string', 'Assigned agent', { get: (d) => d.assignedAgentId }), closedAs: stored('string', 'Closed as'), restructureCount: stored('number', 'Restructures'), topUpCount: stored('number', 'Top-ups'),
      createdAt: { ...stored('date', 'Applied on'), get: (d) => day(d.createdAt) }, disbursedAt: f('date', 'Disbursed on', { get: (d) => day(d.disbursement?.disbursedAt) }),
    },
  },
  payments: {
    label: 'Payments', collection: 'loan_payments',
    fields: {
      paymentId: stored('string', 'Payment'), loanId: stored('string', 'Loan'), amountPaise: stored('money', 'Amount'), channel: stored('string', 'Channel'), status: stored('string', 'Status'),
      receiptNo: stored('string', 'Receipt'), agentId: stored('string', 'Agent'), createdAt: { ...stored('date', 'Date'), get: (d) => day(d.createdAt) },
    },
  },
  grievances: {
    label: 'Grievances', collection: 'grievances',
    fields: {
      grvId: stored('string', 'Grievance'), category: stored('string', 'Category'), status: stored('string', 'Status'), loanId: stored('string', 'Loan'), assignedTo: stored('string', 'Assigned to'),
      rating: stored('number', 'Rating'), createdAt: { ...stored('date', 'Filed on'), get: (d) => day(d.createdAt) }, slaDueAt: { ...stored('date', 'SLA due'), get: (d) => day(d.slaDueAt) },
      resolvedAt: { ...stored('date', 'Resolved on'), get: (d) => day(d.resolvedAt) },
    },
  },
  collections: {
    label: 'Agent collections', collection: 'agent_collections',
    fields: {
      collectionId: stored('string', 'Collection'), agentId: stored('string', 'Agent'), loanId: stored('string', 'Loan'), status: stored('string', 'Status'),
      cashPaise: stored('money', 'Cash'), onlinePaise: stored('money', 'Online'), createdAt: { ...stored('date', 'Date'), get: (d) => day(d.createdAt) },
    },
  },
  rewards: {
    label: 'Referral rewards', collection: 'referral_rewards',
    fields: {
      rwdId: stored('string', 'Reward'), loanId: stored('string', 'Loan'), amountPaise: stored('money', 'Amount'), status: stored('string', 'Status'),
      createdAt: { ...stored('date', 'Earned on'), get: (d) => day(d.createdAt) }, paidAt: { ...stored('date', 'Paid on'), get: (d) => day(d.paidAt) },
    },
  },
  messages: {
    label: 'Message deliveries', collection: 'message_deliveries',
    fields: {
      msgId: stored('string', 'Message'), template: stored('string', 'Template'), channel: stored('string', 'Channel'), status: stored('string', 'Status'), category: stored('string', 'Category'),
      reason: stored('string', 'Reason'), attempts: stored('number', 'Attempts'), createdAt: { ...stored('date', 'Date'), get: (d) => day(d.createdAt) },
    },
  },
};
// message_deliveries stores the template under `code`
DATASETS.messages.fields.template = f('string', 'Template', { get: (d) => d.code });
const read = (field, key, doc) => { const v = field.get ? field.get(doc) : doc[key]; return v === undefined ? null : ts(v) ? day(v) : v; };

const OPS = {
  string: ['eq', 'ne', 'in', 'contains'], boolean: ['eq', 'ne'],
  number: ['eq', 'ne', 'gt', 'gte', 'lt', 'lte', 'between', 'in'], money: ['eq', 'ne', 'gt', 'gte', 'lt', 'lte', 'between'], date: ['eq', 'gte', 'lte', 'between'],
};
const FNS = ['count', 'sum', 'avg', 'min', 'max'];

const scalar = z.union([z.string().max(100), z.number(), z.boolean()]);
const defSchema = z.object({
  dataset: z.enum(Object.keys(DATASETS)),
  columns: z.array(z.string()).min(1).max(20),
  filters: z.array(z.object({ field: z.string(), op: z.enum(['eq', 'ne', 'in', 'contains', 'gt', 'gte', 'lt', 'lte', 'between']), value: z.union([scalar, z.array(scalar).min(1).max(50)]) }).strict()).max(8).default([]),
  sort: z.object({ field: z.string(), dir: z.enum(['asc', 'desc']).default('asc') }).strict().optional(),
  groupBy: z.string().optional(),
  measures: z.array(z.object({ fn: z.enum(FNS), field: z.string().optional() }).strict()).max(6).default([]),
  limit: z.number().int().min(1).max(MAX_SCAN).default(1000),
}).strict();

function check(def) {
  const ds = DATASETS[def.dataset];
  const field = (k, where) => { if (!ds.fields[k]) throw new AppError(422, 'UNKNOWN_FIELD', undefined, { field: k, in: where }); return ds.fields[k]; };
  def.columns.forEach((c) => field(c, 'columns'));
  for (const x of def.filters) {
    const fd = field(x.field, 'filters');
    if (!OPS[fd.type].includes(x.op)) throw new AppError(422, 'OPERATOR_NOT_ALLOWED', undefined, { field: x.field, op: x.op });
    const vals = Array.isArray(x.value) ? x.value : [x.value];
    if ((x.op === 'in' || x.op === 'between') !== Array.isArray(x.value) || (x.op === 'between' && vals.length !== 2)) throw new AppError(422, 'INVALID_FILTER_VALUE', undefined, { field: x.field });
    const okType = { string: 'string', boolean: 'boolean', number: 'number', money: 'number' }[fd.type];
    for (const v of vals) {
      const ok = fd.type === 'date' ? typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) : typeof v === okType;
      if (!ok) throw new AppError(422, 'INVALID_FILTER_VALUE', undefined, { field: x.field });
    }
  }
  if (def.sort && !(def.groupBy && (def.sort.field === 'count' || def.measures.some((m) => m.fn !== 'count' && def.sort.field === `${m.fn}_${m.field}`)))) field(def.sort.field, 'sort');
  if (def.groupBy) field(def.groupBy, 'groupBy');
  for (const m of def.measures) {
    if (!def.groupBy) throw new AppError(422, 'MEASURES_NEED_GROUPBY');
    if (m.fn !== 'count' && !(m.field && ['number', 'money'].includes(field(m.field, 'measures').type))) throw new AppError(422, 'MEASURE_NEEDS_NUMERIC_FIELD', undefined, { fn: m.fn });
  }
  return ds;
}

const matches = (v, x) => {
  const a = x.value;
  if (v === null) return false;
  switch (x.op) {
    case 'eq': return v === a;
    case 'ne': return v !== a;
    case 'in': return a.includes(v);
    case 'contains': return String(v).toLowerCase().includes(String(a).toLowerCase());
    case 'gt': return v > a;
    case 'gte': return v >= a;
    case 'lt': return v < a;
    case 'lte': return v <= a;
    default: return v >= a[0] && v <= a[1]; // between, inclusive
  }
};

const istStart = (iso) => new Date(`${iso}T00:00:00+05:30`);
const nextDay = (iso) => new Date(Date.parse(`${iso}T00:00:00Z`) + 864e5).toISOString().slice(0, 10);

// The one filter Firestore can do on its own: an equality on a stored field, else a date range on a stored date.
function pushDown(ds, def, ref) {
  const eq = def.filters.find((x) => x.op === 'eq' && ds.fields[x.field].native && ds.fields[x.field].type !== 'date');
  if (eq) return ref.where(eq.field, '==', eq.value);
  const range = def.filters.filter((x) => ds.fields[x.field].native && ds.fields[x.field].type === 'date' && ['gte', 'lte', 'between', 'eq'].includes(x.op));
  const first = range[0];
  if (!first) return ref;
  const [lo, hi] = first.op === 'between' ? first.value : first.op === 'eq' ? [first.value, first.value] : first.op === 'gte' ? [first.value, null] : [null, first.value];
  let q = ref;
  if (lo) q = q.where(first.field, '>=', istStart(lo));
  if (hi) q = q.where(first.field, '<', istStart(nextDay(hi)));
  return q;
}

function aggregate(rows, def, ds) {
  const groups = new Map();
  for (const r of rows) {
    const k = r[def.groupBy];
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(r);
  }
  const measures = def.measures.length ? def.measures : [{ fn: 'count' }];
  const keyOf = (m) => (m.fn === 'count' ? 'count' : `${m.fn}_${m.field}`);
  const out = [...groups].map(([k, rs]) => {
    const row = { [def.groupBy]: k };
    for (const m of measures) {
      if (m.fn === 'count') { row.count = rs.length; continue; }
      const xs = rs.map((r) => r[m.field]).filter((v) => typeof v === 'number');
      row[keyOf(m)] = !xs.length ? null : m.fn === 'sum' ? xs.reduce((s, v) => s + v, 0) : m.fn === 'avg' ? Math.round(xs.reduce((s, v) => s + v, 0) / xs.length) : m.fn === 'min' ? Math.min(...xs) : Math.max(...xs);
    }
    return row;
  });
  const columns = [{ key: def.groupBy, label: ds.fields[def.groupBy].label, type: ds.fields[def.groupBy].type },
    ...measures.map((m) => ({ key: keyOf(m), label: m.fn === 'count' ? 'Count' : `${m.fn} of ${ds.fields[m.field].label}`, type: m.fn === 'count' ? 'number' : ds.fields[m.field].type }))];
  return { rows: out, columns };
}

async function run(raw) {
  const def = defSchema.parse(raw);
  const ds = check(def);
  // Rows carry every field a filter, sort, group or measure needs, then are cut down to the chosen columns.
  const needed = new Set([...def.columns, ...def.filters.map((x) => x.field), ...(def.sort && ds.fields[def.sort.field] ? [def.sort.field] : []), ...(def.groupBy ? [def.groupBy] : []), ...def.measures.map((m) => m.field).filter(Boolean)]);
  const snap = await pushDown(ds, def, db().collection(ds.collection)).limit(MAX_SCAN).get();
  let rows = snap.docs.map((d) => d.data()).filter((d) => !ds.exclude?.(d))
    .map((d) => Object.fromEntries([...needed].map((k) => [k, read(ds.fields[k], k, d)])))
    .filter((r) => def.filters.every((x) => matches(r[x.field], x)));
  const total = rows.length;
  const sortRows = () => {
    const { field, dir } = def.sort; const sign = dir === 'asc' ? 1 : -1;
    rows.sort((a, b) => (a[field] === b[field] ? 0 : a[field] === null ? 1 : b[field] === null ? -1 : a[field] < b[field] ? -sign : sign));
  };
  let columns = def.columns.map((k) => ({ key: k, label: ds.fields[k].label, type: ds.fields[k].type }));
  if (def.groupBy) {
    ({ rows, columns } = aggregate(rows, def, ds));
    if (def.sort) sortRows();
  } else {
    if (def.sort) sortRows();
    rows = rows.map((r) => Object.fromEntries(def.columns.map((k) => [k, r[k]])));
  }
  return { dataset: def.dataset, columns, rows: rows.slice(0, def.limit), total: def.groupBy ? rows.length : total, truncated: snap.size >= MAX_SCAN };
}

const rupees = (p) => (p === null ? '' : `${p < 0 ? '-' : ''}${Math.floor(Math.abs(p) / 100)}.${String(Math.abs(p) % 100).padStart(2, '0')}`);
function csvOf(result) {
  return toCsv(result.rows, result.columns.map((c) => ({ header: c.label, value: (r) => (c.type === 'money' && typeof r[c.key] === 'number' ? rupees(r[c.key]) : r[c.key]) })));
}

// Runs and audits (who exported what, how many rows).
async function runAudited(adminId, raw, { csv = false, rptId = null } = {}) {
  const result = await run(raw);
  await db().runTransaction(async (tx) => { audit(tx, { type: 'report_run', uid: adminId, meta: { dataset: result.dataset, rows: result.rows.length, csv, rptId } }); });
  return result;
}

const nameSchema = z.object({ name: z.string().trim().min(3).max(80) });
const savedView = dto({ rptId: true, name: true, definition: { dataset: true, columns: [true], filters: [{ field: true, op: true, value: true }], sort: { field: true, dir: true }, groupBy: true, measures: [{ fn: true, field: true }], limit: true }, createdBy: true, createdAt: true, updatedAt: true });

async function save(adminId, raw, rptId = null) {
  const { name } = nameSchema.parse(raw ?? {});
  const { name: _n, ...rest } = raw;
  const definition = defSchema.parse(rest);
  check(definition);
  const id = rptId ?? newId('rpt');
  const now = new Date();
  await db().runTransaction(async (tx) => {
    const cur = await tx.get(db().doc(`report_defs/${id}`));
    if (rptId && !cur.exists) throw new AppError(404, 'NOT_FOUND');
    tx.set(db().doc(`report_defs/${id}`), { rptId: id, name, definition, createdBy: cur.exists ? cur.data().createdBy : adminId, updatedBy: adminId, createdAt: cur.exists ? cur.data().createdAt : now, updatedAt: now });
    audit(tx, { type: rptId ? 'report_updated' : 'report_saved', uid: adminId, meta: { rptId: id, dataset: definition.dataset } });
  });
  return savedView((await db().doc(`report_defs/${id}`).get()).data());
}

const idParam = (id) => { if (typeof id !== 'string' || !ID('rpt').test(id)) throw new AppError(404, 'NOT_FOUND'); return id; };
async function list() {
  return { reports: (await db().collection('report_defs').orderBy('updatedAt', 'desc').limit(200).get()).docs.map((d) => savedView(d.data())) };
}
async function get(rptId) {
  const s = await db().doc(`report_defs/${idParam(rptId)}`).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  return savedView(s.data());
}
async function runSaved(adminId, rptId, opts) {
  const s = await db().doc(`report_defs/${idParam(rptId)}`).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  return runAudited(adminId, s.data().definition, { ...opts, rptId });
}

// What the builder screen needs: datasets, their fields with types, and the operators each type allows.
function datasets() {
  return {
    datasets: Object.entries(DATASETS).map(([key, d]) => ({ key, label: d.label, fields: Object.entries(d.fields).map(([k, x]) => ({ key: k, label: x.label, type: x.type, ops: OPS[x.type] })) })),
    measures: FNS,
    maxRows: MAX_SCAN,
  };
}

module.exports = { run, runAudited, csvOf, save, list, get, runSaved, datasets, matches, check, defSchema, DATASETS };
