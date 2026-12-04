// Benchmark do SSF: formata 1 milhão de números por formato.
//
// JIT:  dart run tool/ssf_bench.dart
// AOT:  dart compile exe tool/ssf_bench.dart -o build/ssf_bench.exe
//       build/ssf_bench.exe
import 'package:sheetjs_dart/src/ssf/ssf.dart';

const int n = 1000000;

void main() {
  // Valores pré-calculados para não medir a geração.
  final decimais = List<double>.generate(n, (i) => (i * 7919 % 2000003) / 7.0 - 50000);
  final inteiros = List<double>.generate(n, (i) => (i * 7919 % 2000003) - 1000000.0);
  final datas = List<double>.generate(n, (i) => 30000.0 + (i * 7919) % 40000);
  final dataHora = List<double>.generate(n, (i) => 30000 + ((i * 7919) % 40000000) / 1000.0);

  final casos = <(String, List<double>, String)>[
    ('General', decimais, 'decimais'),
    ('General', inteiros, 'inteiros'),
    ('#,##0.00', decimais, 'decimais'),
    ('dd/mm/yyyy', datas, 'datas inteiras'),
    ('dd/mm/yyyy hh:mm:ss', dataHora, 'data e hora'),
    ('0.00%', decimais, 'decimais'),
  ];

  // Aquecimento (JIT) e pré-compilação dos formatos.
  for (final (f, v, _) in casos) {
    _rodada(f, v, 200000);
  }

  print('SSF.format — ${n ~/ 1000}k chamadas por formato');
  for (final (f, v, desc) in casos) {
    final sw = Stopwatch()..start();
    final sink = _rodada(f, v, n);
    sw.stop();
    final ns = sw.elapsedMicroseconds * 1000 / n;
    print('  ${f.padRight(22)} ${desc.padRight(15)} ${ns.toStringAsFixed(1).padLeft(7)} ns/op'
        '   (${sw.elapsedMilliseconds} ms, checksum $sink)');
  }
}

int _rodada(String f, List<double> v, int count) {
  var sink = 0;
  for (var i = 0; i < count; ++i) {
    sink += SSF.format(f, v[i]).length;
  }
  return sink;
}
