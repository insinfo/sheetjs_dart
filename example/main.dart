// Example: reads the sample workbook, prints a summary, converts it and edits
// it in place.
// Usage: dart run example/main.dart [file.ods]
import 'package:sheetjs_dart/io.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args[0] : 'test/fixtures/amostra.ods';

  // 1) parse into the SheetJS model
  final wb = readFile(path);
  for (final name in wb.sheetNames) {
    final ws = wb.sheets[name]!;
    print('$name: ${ws.refString}, ${ws.cells.length} cells, ${ws.merges.length} merges');
  }
  final rows = XLSX.utils.sheetToJson(wb.sheets['Produtos'], header: 1, raw: false);
  print('Produtos, first 3 rows: ${rows.take(3).toList()}');

  // 2) conversions
  writeFile(wb, 'out.xlsx');
  writeFile(wb, 'out.csv'); // first sheet

  // 3) in-place editing, preserving styles and the rest of the package
  final doc = openOds(path);
  final s = doc.sheet('Produtos')!;
  print('A2 before: ${s.getValue('A2')}');
  s.setValue('A2', 'DONE');
  s.appendRow(['P-099', 'New product', 9.9]);
  saveOds(doc, 'out-edited.ods');
  print('A2 after: ${openOds('out-edited.ods').sheet('Produtos')!.getValue('A2')}');
}
