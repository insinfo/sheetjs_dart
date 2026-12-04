// Smoke test without dart:io, to compile for the web (dart2js) and run on
// Node: confirms that ZIP, XML, SSF and the editor work with JavaScript
// numbers, and that the browser helpers of `web.dart` download and read
// blobs (tool/web_smoke_node.js stands in for `document`).
//
//   dart compile js -O2 -o build/web_smoke.js tool/web_smoke.dart
//   node tool/web_smoke_node.js build/web_smoke.js
import 'dart:js_interop';

import 'package:sheetjs_dart/web.dart';

/// Downloads recorded by the fake `document` of tool/web_smoke_node.js.
@JS('__downloads')
external JSArray<_Download> get _downloads;

extension type _Download._(JSObject _) implements JSObject {
  external String get name;
  external String get type;
  external JSObject get blob;
}

void _check(bool ok, String what) {
  if (!ok) throw StateError('failed: $what');
}

Future<void> main() async {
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

  // web.dart: writeFile downloads, readBlob reads the downloaded blob back
  writeFile(wb, 'relatorio.xlsx');
  downloadBytes(XLSX.write(wb, const WriteOptions(bookType: BookType.ods)), 'copia.ods',
      revokeAfter: Duration.zero);
  writeFile(wb, 'dados.csv');
  final downloads = _downloads.toDart;
  _check(downloads.length == 3, 'web: downloads (${downloads.length})');
  _check(downloads[0].name == 'relatorio.xlsx' && downloads[0].type == BookType.xlsx.mimeType, 'web: xlsx name and type');
  _check(downloads[1].type == BookType.ods.mimeType && downloads[2].type == 'text/csv', 'web: ods and csv types');
  for (final d in downloads) {
    final back = await readBlob(d.blob);
    _check(back.sheets[back.sheetNames.first]!['A2']!.v == 'Ação', 'web: readBlob ${d.name}');
  }
  final ods = await openOdsBlob(downloads[1].blob);
  _check(ods.sheet(0)!.getValue('B2') == 1234.5, 'web: openOdsBlob');
  _check((await readBlobBytes(downloads[2].blob)).length > 10, 'web: readBlobBytes');
  var rejected = false;
  try {
    await readBlob('not a blob');
  } on ArgumentError {
    rejected = true;
  }
  _check(rejected, 'web: readBlob rejects a Dart object');

  print('web_smoke: ok');
}
