// Command-line converter, in the style of the SheetJS xlsx-cli.
// Usage: dart run sheetjs_dart:sheetjs <input> [output] [--sheet name] [--fs ;]
//   Without an output, prints the sheet as CSV to stdout.
//   The output format comes from the extension (.xlsx .ods .fods .csv .txt .html .json).
import 'dart:convert';
import 'dart:io';

import 'package:sheetjs_dart/io.dart';

void main(List<String> args) {
  String? sheet, fs;
  final pos = <String>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--sheet' || '-s':
        sheet = args[++i];
      case '--fs':
        fs = args[++i];
      case '--help' || '-h':
        stdout.writeln('usage: sheetjs <input> [output] [--sheet name] [--fs separator]');
        return;
      default:
        pos.add(args[i]);
    }
  }
  if (pos.isEmpty) {
    stderr.writeln('usage: sheetjs <input> [output] [--sheet name] [--fs separator]');
    exitCode = 64;
    return;
  }
  final wb = readFile(pos[0]);
  final name = sheet ?? wb.sheetNames.first;
  final ws = wb.sheets[name];
  if (ws == null) {
    stderr.writeln('sheet not found: $name (available: ${wb.sheetNames.join(', ')})');
    exitCode = 1;
    return;
  }
  if (pos.length < 2) {
    stdout.writeln(XLSX.utils.sheetToCsv(ws, fs: fs ?? ','));
    return;
  }
  final out = pos[1];
  if (out.toLowerCase().endsWith('.json')) {
    File(out).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(
        XLSX.utils.sheetToJson(ws, raw: false)));
    return;
  }
  final bt = bookTypeFromPath(out);
  writeFile(wb, out, WriteOptions(bookType: bt, sheet: name, fs: fs ?? ','));
}
