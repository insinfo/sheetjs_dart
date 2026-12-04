// Smoke test without dart:io, to compile for the web (dart2js) and run on
// Node: confirms that ZIP, XML, SSF and the editor work with JavaScript
// numbers.
//
//   dart compile js -O2 -o build/web_smoke.js tool/web_smoke.dart
//   node -e "globalThis.self=globalThis;require('./build/web_smoke.js')"
import 'package:sheetjs_dart/sheetjs_dart.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('failed: $what');
}

void main() {
  const u = SheetUtils();
  final ws = u.aoaToSheet([
    ['Nome', 'Valor', 'Data', 'Ativo'],
    ['Ação', 1234.5, DateTime.utc(2024, 2, 29), true],
    ['Útil', -0.125, DateTime.utc(1900, 3, 1), false],
  ]);
  ws['E2'] = Cell.formula('B2*2', 2469);
  ws.updateRef();
  final wb = u.bookNew(ws, 'Planilha');

  for (final bt in [BookType.xlsx, BookType.ods, BookType.fods, BookType.csv]) {
    final back = XLSX.read(XLSX.write(wb, WriteOptions(bookType: bt)));
    final s = back.sheets[back.sheetNames.first]!;
    _check(s['A2']!.v == 'Ação', '${bt.name}: text');
    _check(s['B2']!.v == 1234.5, '${bt.name}: number');
    _check(s['C2']!.v == 45351, '${bt.name}: date (${s['C2']!.v})');
  }

  // styles survive dart2js (value equality, identity maps)
  const bold = CellStyle(font: CellFont(bold: true, color: SheetColor.red), fill: CellFill.solid(SheetColor.yellow));
  final styled = u.aoaToSheet([
    ['a', 1.5]
  ]);
  styled.setStyle('A1:B1', bold);
  styled.freeze(rows: 1);
  styled.dataValidations.add(DataValidation.list('A2:A9', items: ['x', 'y']));
  final sb = XLSX.read(XLSX.write(u.bookNew(styled, 'S')), const ReadOptions(cellStyles: true)).sheets['S']!;
  _check(sb['B1']!.style!.font!.bold && sb['B1']!.style!.fill == bold.fill, 'xlsx: style');
  _check(sb.view!.frozenRows == 1 && sb.dataValidations.single.formula1 == '"x,y"', 'xlsx: sheet features');

  _check(SSF.format('#,##0.00', 1234567.891) == '1,234,567.89', 'SSF number');
  _check(SSF.format('dd/mm/yyyy hh:mm', 45351.5) == '29/02/2024 12:00', 'SSF date');
  _check(SSF.format('0.00%', 0.125) == '12.50%', 'SSF percent');

  final doc = OdsDocument.fromWorkBook(wb);
  doc.sheet(0)!.setValue('A3', 'Editado');
  doc.sheet(0)!.setValue('B1000000', 7);
  final s2 = XLSX.read(doc.save()).sheets['Planilha']!;
  _check(s2['A3']!.v == 'Editado', 'OdsDocument: edit');
  _check(s2['B1000000']!.v == 7, 'OdsDocument: distant row');

  print('web_smoke: ok');
}
