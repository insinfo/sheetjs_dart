// SSF benchmark: formats 1 million numbers per format.
//
// JIT:  dart run tool/ssf_bench.dart
// AOT:  dart compile exe tool/ssf_bench.dart -o build/ssf_bench.exe
//       build/ssf_bench.exe
import 'package:sheetjs_dart/src/ssf/ssf.dart';

const int n = 1000000;

void main() {
  // Precomputed values so generation is not measured.
  final decimals = List<double>.generate(n, (i) => (i * 7919 % 2000003) / 7.0 - 50000);
  final integers = List<double>.generate(n, (i) => (i * 7919 % 2000003) - 1000000.0);
  final dates = List<double>.generate(n, (i) => 30000.0 + (i * 7919) % 40000);
  final dateTimes = List<double>.generate(n, (i) => 30000 + ((i * 7919) % 40000000) / 1000.0);

  final cases = <(String, List<double>, String)>[
    ('General', decimals, 'decimals'),
    ('General', integers, 'integers'),
    ('#,##0.00', decimals, 'decimals'),
    ('dd/mm/yyyy', dates, 'whole dates'),
    ('dd/mm/yyyy hh:mm:ss', dateTimes, 'date and time'),
    ('0.00%', decimals, 'decimals'),
  ];

  // Warm-up (JIT) and precompilation of the formats.
  for (final (f, v, _) in cases) {
    _run(f, v, 200000);
  }

  print('SSF.format — ${n ~/ 1000}k calls per format');
  for (final (f, v, desc) in cases) {
    final sw = Stopwatch()..start();
    final sink = _run(f, v, n);
    sw.stop();
    final ns = sw.elapsedMicroseconds * 1000 / n;
    print('  ${f.padRight(22)} ${desc.padRight(15)} ${ns.toStringAsFixed(1).padLeft(7)} ns/op'
        '   (${sw.elapsedMilliseconds} ms, checksum $sink)');
  }
}

int _run(String f, List<double> v, int count) {
  var sink = 0;
  for (var i = 0; i < count; ++i) {
    sink += SSF.format(f, v[i]).length;
  }
  return sink;
}
