// Benchmark of the ZIP/DEFLATE module against the SDK's zlib (dart:io).
//
// Usage: dart run tool/bench_zip.dart [file.ods]
//      dart compile exe tool/bench_zip.dart -o bench.exe && bench.exe
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// ignore: avoid_relative_lib_imports
import '../lib/src/zip/zip.dart';

const _defaultOds =
    'test/fixtures/amostra.ods';

/// Runs [body] [runs] times (after a warm-up) and returns the best time in
/// milliseconds.
double _best(int runs, void Function() body) {
  body();
  var best = double.infinity;
  for (var i = 0; i < runs; i++) {
    final sw = Stopwatch()..start();
    body();
    final ms = sw.elapsedMicroseconds / 1000;
    if (ms < best) best = ms;
  }
  return best;
}

String _mbs(int bytes, double ms) =>
    '${(bytes / 1048576 / (ms / 1000)).toStringAsFixed(1).padLeft(7)} MB/s';

String _ms(double ms) => '${ms.toStringAsFixed(1).padLeft(8)} ms';

/// Synthetic XML text (~[size] bytes) with varied values, less repetitive
/// than the real content.xml. The words are kept in Portuguese (with accents)
/// so the text also exercises non-ASCII UTF-8.
Uint8List _syntheticXml(int size) {
  final r = Random(42);
  const words = [
    'contrato',
    'pagamento',
    'secretaria',
    'municipal',
    'saúde',
    'educação',
    'empenho',
    'liquidação',
    'fornecedor',
    'serviço',
    'material',
    'obra',
    'janeiro',
    'fevereiro',
    'março',
    'processo',
    'licitação',
    'dispensa',
  ];
  final sb = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n'
      '<office:document-content><office:body><office:spreadsheet>');
  var row = 0;
  while (sb.length < size) {
    sb.write('<table:table-row table:style-name="ro${row % 4}">');
    for (var c = 0; c < 10; c++) {
      switch (r.nextInt(3)) {
        case 0:
          final v = r.nextInt(10000000) / 100;
          sb.write('<table:table-cell table:style-name="ce${r.nextInt(30)}" '
              'office:value-type="float" office:value="$v" '
              'calcext:value-type="float"><text:p>$v</text:p>'
              '</table:table-cell>');
        case 1:
          sb.write('<table:table-cell office:value-type="string" '
              'calcext:value-type="string"><text:p>');
          final nw = 1 + r.nextInt(6);
          for (var w = 0; w < nw; w++) {
            if (w > 0) sb.write(' ');
            sb.write(words[r.nextInt(words.length)]);
          }
          sb.write(' ${r.nextInt(100000)}</text:p></table:table-cell>');
        default:
          sb.write('<table:table-cell office:value-type="date" '
              'office:date-value="20${10 + r.nextInt(15)}-0${1 + r.nextInt(9)}-'
              '${10 + r.nextInt(18)}"><text:p>x</text:p></table:table-cell>');
      }
    }
    sb.write('</table:table-row>\n');
    row++;
  }
  sb.write('</office:spreadsheet></office:body></office:document-content>');
  return Uint8List.fromList(utf8.encode(sb.toString()));
}

void _benchInflate(String label, Uint8List raw, int size, int runs) {
  final sdk = ZLibCodec(raw: true);
  final tMine = _best(runs, () => inflateRaw(raw, expectedSize: size));
  final tMineNoSize = _best(runs, () => inflateRaw(raw));
  final tSdk = _best(runs, () => sdk.decode(raw));
  stdout.writeln('inflate $label (${raw.length} -> $size bytes)');
  stdout.writeln(
      '  sheetjs_dart (expectedSize) ${_ms(tMine)} ${_mbs(size, tMine)}');
  stdout.writeln('  sheetjs_dart (no size)      ${_ms(tMineNoSize)} '
      '${_mbs(size, tMineNoSize)}');
  stdout.writeln(
      '  zlib (dart:io)              ${_ms(tSdk)} ${_mbs(size, tSdk)}');
}

void _benchDeflate(String label, Uint8List data, List<int> levels, int runs) {
  stdout.writeln('deflate $label (${data.length} bytes)');
  for (final level in levels) {
    final sdk = ZLibCodec(raw: true, level: level);
    late Uint8List mine;
    late List<int> ref;
    final tMine = _best(runs, () => mine = deflateRaw(data, level: level));
    final tSdk = _best(runs, () => ref = sdk.encode(data));
    final ratio = (mine.length / ref.length - 1) * 100;
    stdout.writeln('  level $level: sheetjs_dart ${_ms(tMine)} '
        '${_mbs(data.length, tMine)} ${mine.length.toString().padLeft(9)} B | '
        'zlib ${_ms(tSdk)} ${_mbs(data.length, tSdk)} '
        '${ref.length.toString().padLeft(9)} B | '
        'size ${ratio >= 0 ? '+' : ''}${ratio.toStringAsFixed(2)}%');
    if (!_same(inflateRaw(mine, expectedSize: data.length), data)) {
      stdout.writeln('  ERROR: round trip failed at level $level');
    }
  }
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : _defaultOds;
  final bytes = File(path).readAsBytesSync();

  final swZip = Stopwatch()..start();
  final archive = ZipArchive.decode(bytes);
  var total = 0;
  for (final e in archive.entries) {
    total += e.content.length;
  }
  stdout.writeln('ZipArchive.decode + content of all entries: '
      '${swZip.elapsedMilliseconds} ms ($total bytes)');

  final entry = archive.find('content.xml')!;
  final xml = entry.content;
  final raw = entry.rawData;
  _benchInflate('ODS content.xml', raw, xml.length, 10);
  _benchDeflate('ODS content.xml', xml, [1, 6, 9], 3);

  final synth = _syntheticXml(20 * 1024 * 1024);
  final synthZ =
      Uint8List.fromList(ZLibCodec(raw: true, level: 6).encode(synth));
  _benchInflate('synthetic XML 20 MB', synthZ, synth.length, 5);
  _benchDeflate('synthetic XML 20 MB', synth, [1, 6, 9], 2);

  final swCrc = Stopwatch()..start();
  var c = 0;
  for (var i = 0; i < 5; i++) {
    c ^= crc32(synth);
  }
  final crcMs = swCrc.elapsedMicroseconds / 1000 / 5;
  stdout.writeln('crc32 synthetic XML: ${_ms(crcMs)} '
      '${_mbs(synth.length, crcMs)} (${c.toRadixString(16)})');
}
