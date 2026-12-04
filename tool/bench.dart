// Benchmark of the main operations on the fake sample (tool/gen_amostra.dart).
// Usage: dart run tool/bench.dart [file.ods] [repetitions]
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
    'XLSX.read(generated ods)': () => XLSX.read(ods),
    'sheetToJson (all sheets)': () {
      for (final n in wb.sheetNames) {
        u.sheetToJson(wb.sheets[n]);
      }
    },
    'sheetToCsv (all sheets)': () {
      for (final n in wb.sheetNames) {
        u.sheetToCsv(wb.sheets[n]);
      }
    },
    'OdsDocument.open': () => doc = OdsDocument.open(bytes),
    'OdsDocument: 1 edit + save': () {
      doc.sheet('Produtos')!.setValue('A2', 'x');
      doc.save();
    },
  };

  stdout.writeln('${bytes.length ~/ 1024} KiB, best of $reps runs:');
  for (final e in cases.entries) {
    e.value(); // warm-up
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
