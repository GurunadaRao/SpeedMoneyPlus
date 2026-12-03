// CSV for staff exports. Cells that start with = + - @ (or tab/CR) get a leading ' so a spreadsheet never runs them as a
// formula (CSV injection); quotes, commas and newlines are escaped per RFC 4180.
const cell = (v) => {
  if (v === null || v === undefined) return '';
  let s = v instanceof Date ? v.toISOString() : v?.toDate ? v.toDate().toISOString() : typeof v === 'object' ? JSON.stringify(v) : String(v);
  if (/^[=+\-@\t\r]/.test(s) && typeof v !== 'number') s = `'${s}`;
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};

// columns: [{ header, key | value:(row)=>any }]
const toCsv = (rows, columns) => {
  const get = (r, c) => (typeof c.value === 'function' ? c.value(r) : r[c.key]);
  return `${[columns.map((c) => cell(c.header)).join(','), ...rows.map((r) => columns.map((c) => cell(get(r, c))).join(','))].join('\r\n')}\r\n`;
};

module.exports = { toCsv, cell };
