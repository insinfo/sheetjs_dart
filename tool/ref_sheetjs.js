// Generates the reference from the original SheetJS to compare against the port.
// Usage: TZ=UTC node tool/ref_sheetjs.js <xlsx.full.min.js> <file> <output.json> [options-json]
// Writes, per sheet: !ref, !merges, cells (t, v, w, f, F, z, l) and sheet_to_csv.
const fs = require('fs');
const [, , lib, file, out, optsJson] = process.argv;
const XLSX = require(lib);
const opts = Object.assign({ dense: true }, optsJson ? JSON.parse(optsJson) : {});
const wb = XLSX.read(opts.type === 'string' ? fs.readFileSync(file, 'utf8') : fs.readFileSync(file), opts);
const res = { SheetNames: wb.SheetNames, Names: (wb.Workbook || {}).Names || [], Hidden: ((wb.Workbook || {}).Sheets || []).map(s => s.Hidden || 0), date1904: !!(((wb.Workbook || {}).WBProps || {}).date1904), sheets: {} };
for (const name of wb.SheetNames) {
  const ws = wb.Sheets[name];
  if (!ws) continue;
  const cells = [];
  const data = ws['!data'] || [];
  for (let r = 0; r < data.length; r++) {
    const row = data[r];
    if (!row) continue;
    for (let c = 0; c < row.length; c++) {
      const x = row[c];
      if (!x) continue;
      const o = { r, c, t: x.t };
      if (x.v !== undefined) o.v = x.v instanceof Date ? x.v.toISOString() : x.v;
      if (x.w !== undefined) o.w = x.w;
      if (x.f !== undefined) o.f = x.f;
      if (x.F !== undefined) o.F = x.F;
      if (x.z !== undefined) o.z = x.z;
      if (x.l) o.l = x.l.Target;
      if (x.c) o.cm = x.c.map(k => k.t);
      cells.push(o);
    }
  }
  res.sheets[name] = {
    ref: ws['!ref'] || null,
    merges: (ws['!merges'] || []).map(m => XLSX.utils.encode_range(m)),
    cells,
    csv: XLSX.utils.sheet_to_csv(ws),
    json: XLSX.utils.sheet_to_json(ws, { header: 1, raw: false }),
  };
}
fs.writeFileSync(out, JSON.stringify(res));
console.log('ok', wb.SheetNames.join(','));
