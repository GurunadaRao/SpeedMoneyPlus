// Response allow-lists. Never return a Firestore document directly: describe exactly which fields leave the server.
//   const loanDto = dto({ loanId: true, status: true, nominee: { name: true }, items: [{ n: true }] });
//   res.json(loanDto(doc));
// `true` = a scalar (or Firestore Timestamp → ISO string). Objects/arrays must spell out their own allow-list, so a
// nested secret can't ride along inside an allowed field. Fields not listed — or absent — are dropped.
const { ser } = require('../lib/serialize');

const isTimestamp = (v) => v && typeof v.toDate === 'function';
const isObject = (v) => v && typeof v === 'object' && !isTimestamp(v) && !(v instanceof Date);

function shape(v, spec) {
  if (v === undefined || v === null) return null;
  if (v instanceof Date) return v.toISOString();
  if (spec === true) {
    if (isObject(v) && !Array.isArray(v)) throw new Error('dto: nested object needs an explicit allow-list');
    return ser(v);
  }
  if (Array.isArray(spec)) return Array.isArray(v) ? v.map((x) => shape(x, spec[0])) : [];
  return Object.fromEntries(Object.keys(spec).filter((k) => v[k] !== undefined).map((k) => [k, shape(v[k], spec[k])]));
}

const dto = (spec) => (doc) => shape(doc, spec);

module.exports = { dto };
