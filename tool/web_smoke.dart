// Teste de fumaça sem dart:io, para compilar para a web (dart2js) e rodar
// no Node: confirma que ZIP, XML, SSF e o editor funcionam com os números
// do JavaScript.
//
//   dart compile js -O2 -o build/web_smoke.js tool/web_smoke.dart
//   node -e "globalThis.self=globalThis;require('./build/web_smoke.js')"
import 'package:sheetjs_dart/sheetjs_dart.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('falhou: $what');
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
    _check(s['A2']!.v == 'Ação', '${bt.name}: texto');
    _check(s['B2']!.v == 1234.5, '${bt.name}: número');
    _check(s['C2']!.v == 45351, '${bt.name}: data (${s['C2']!.v})');
  }

  _check(SSF.format('#,##0.00', 1234567.891) == '1,234,567.89', 'SSF número');
  _check(SSF.format('dd/mm/yyyy hh:mm', 45351.5) == '29/02/2024 12:00', 'SSF data');
  _check(SSF.format('0.00%', 0.125) == '12.50%', 'SSF percentual');

  final doc = OdsDocument.fromWorkBook(wb);
  doc.sheet(0)!.setValue('A3', 'Editado');
  doc.sheet(0)!.setValue('B1000000', 7);
  final s2 = XLSX.read(doc.save()).sheets['Planilha']!;
  _check(s2['A3']!.v == 'Editado', 'OdsDocument: edição');
  _check(s2['B1000000']!.v == 7, 'OdsDocument: linha distante');

  print('web_smoke: ok');
}
