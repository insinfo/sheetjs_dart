// Benchmark das operações principais sobre a amostra fictícia (tool/gen_amostra.dart).
// Uso: dart run tool/bench.dart [arquivo.ods] [repetições]
//      dart compile exe tool/bench.dart -o bench.exe && ./bench.exe
import 'dart:io';
import 'dart:typed_data';

import 'package:sheetjs_dart/sheetjs_dart.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args[0] : 'test/fixtures/amostra.ods';
  final reps = args.length > 1 ? int.parse(args[1]) : 5;
  final bytes = File(path).readAsBytesSync();
  const u = SheetUtils();

  late WorkBook wb;
  late Uint8List xlsx, ods;
  late OdsDocument doc;
  final cases = <String, void Function()>{
    'XLSX.read(ods)': () => wb = XLSX.read(bytes),
    'XLSX.read(ods, cellNF+cellDates)': () => XLSX.read(bytes, const ReadOptions(cellNF: true, cellDates: true)),
    'XLSX.write(xlsx)': () => xlsx = XLSX.write(wb),
    'XLSX.read(xlsx)': () => XLSX.read(xlsx),
    'XLSX.write(ods)': () => ods = XLSX.write(wb, const WriteOptions(bookType: BookType.ods)),
    'XLSX.read(ods gerado)': () => XLSX.read(ods),
    'sheetToJson (todas)': () {
      for (final n in wb.sheetNames) {
        u.sheetToJson(wb.sheets[n]);
      }
    },
    'sheetToCsv (todas)': () {
      for (final n in wb.sheetNames) {
        u.sheetToCsv(wb.sheets[n]);
      }
    },
    'OdsDocument.open': () => doc = OdsDocument.open(bytes),
    'OdsDocument: 1 edição + save': () {
      doc.sheet('Produtos')!.setValue('A2', 'x');
      doc.save();
    },
  };

  stdout.writeln('${bytes.length ~/ 1024} KiB, melhor de $reps execuções:');
  for (final e in cases.entries) {
    e.value(); // aquecimento
    var best = 1 << 62;
    for (var i = 0; i < reps; i++) {
      final sw = Stopwatch()..start();
      e.value();
      final t = sw.elapsedMicroseconds;
      if (t < best) best = t;
    }
    stdout.writeln('  ${e.key.padRight(34)} ${(best / 1000).toStringAsFixed(1).padLeft(8)} ms');
  }
}
