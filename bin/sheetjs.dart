// Conversor de linha de comando, no estilo do xlsx-cli do SheetJS.
// Uso: dart run sheetjs_dart:sheetjs <entrada> [saida] [--sheet nome] [--fs ;]
//   Sem saída, escreve a planilha como CSV na saída padrão.
//   O formato de saída vem da extensão (.xlsx .ods .fods .csv .txt .html .json).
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
        stdout.writeln('uso: sheetjs <entrada> [saida] [--sheet nome] [--fs separador]');
        return;
      default:
        pos.add(args[i]);
    }
  }
  if (pos.isEmpty) {
    stderr.writeln('uso: sheetjs <entrada> [saida] [--sheet nome] [--fs separador]');
    exitCode = 64;
    return;
  }
  final wb = readFile(pos[0]);
  final name = sheet ?? wb.sheetNames.first;
  final ws = wb.sheets[name];
  if (ws == null) {
    stderr.writeln('planilha não encontrada: $name (há ${wb.sheetNames.join(', ')})');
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
