// Testes do módulo ZIP/DEFLATE (lib/src/zip).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// O pacote não tem .dart_tool (sem pub get), então o import é relativo.
// ignore: avoid_relative_lib_imports
import '../lib/src/zip/zip.dart';
import 'harness.dart';

const _odsPath =
    'test/fixtures/amostra.ods';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List _random(int n, int seed) {
  final r = Random(seed);
  final b = Uint8List(n);
  for (var i = 0; i < n; i++) {
    b[i] = r.nextInt(256);
  }
  return b;
}

/// XML sintético parecido com o content.xml de uma planilha.
Uint8List _syntheticXml(int approxSize, int seed) {
  final r = Random(seed);
  final sb = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n'
      '<office:document-content><office:body><office:spreadsheet>'
      '<table:table table:name="Planilha1">');
  var row = 0;
  while (sb.length < approxSize) {
    sb.write('<table:table-row table:style-name="ro${row % 3}">');
    for (var c = 0; c < 8; c++) {
      switch (r.nextInt(4)) {
        case 0:
          final v = r.nextInt(100000);
          sb.write('<table:table-cell office:value-type="float" '
              'office:value="$v" calcext:value-type="float">'
              '<text:p>$v</text:p></table:table-cell>');
        case 1:
          sb.write('<table:table-cell office:value-type="string" '
              'calcext:value-type="string"><text:p>Item ${r.nextInt(500)} '
              'da linha $row</text:p></table:table-cell>');
        case 2:
          sb.write('<table:table-cell table:style-name="ce${r.nextInt(9)}"/>');
        default:
          sb.write('<table:table-cell table:number-columns-repeated="'
              '${1 + r.nextInt(3)}"/>');
      }
    }
    sb.write('</table:table-row>\n');
    row++;
  }
  sb.write('</table:table></office:spreadsheet></office:body>'
      '</office:document-content>');
  return _bytes(sb.toString());
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _roundTrip(Uint8List data, int level, [String what = '']) {
  final z = deflateRaw(data, level: level);
  final back = inflateRaw(z);
  expectTrue(_sameBytes(back, data),
      'ida e volta falhou ($what, nível $level, ${data.length} bytes)');
  final back2 = inflateRaw(z, expectedSize: data.length);
  expectTrue(_sameBytes(back2, data), 'com expectedSize ($what, nível $level)');
  // O zlib do SDK também precisa aceitar o fluxo.
  final sdk = ZLibCodec(raw: true).decode(z);
  expectTrue(_sameBytes(Uint8List.fromList(sdk), data),
      'zlib do SDK não leu ($what, nível $level)');
}

String? _python() {
  for (final exe in ['python', 'python3']) {
    try {
      final r = Process.runSync(exe, ['--version']);
      if (r.exitCode == 0) return exe;
    } catch (_) {}
  }
  return null;
}

/// Valida um ZIP com o `zipfile` do Python e com `unzip -t`, se existirem.
void _externalValidate(Uint8List zip, String label) {
  final dir = Directory.systemTemp.createTempSync('zip_test_');
  try {
    final f = File('${dir.path}${Platform.pathSeparator}$label.zip')
      ..writeAsBytesSync(zip);
    final py = _python();
    if (py != null) {
      final r = Process.runSync(py, [
        '-I',
        '-c',
        'import sys, zipfile\n'
            'z = zipfile.ZipFile(sys.argv[1])\n'
            'bad = z.testzip()\n'
            'print("OK" if bad is None else "RUIM " + bad)',
        f.path,
      ]);
      expect((r.stdout as String).trim(), 'OK',
          reason: 'python zipfile: ${r.stderr}');
    }
    try {
      final r = Process.runSync('unzip', ['-tq', f.path]);
      expect(r.exitCode, 0, reason: 'unzip -t: ${r.stdout}${r.stderr}');
    } on ProcessException {
      // unzip indisponível
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}

/// Monta manualmente um ZIP64 (tamanhos e deslocamento em campos extras).
Uint8List _handmadeZip64(String name, Uint8List data) {
  final nb = utf8.encode(name);
  final crc = crc32(data);
  final b = BytesBuilder();
  void w16(int v) => b.add([v & 255, (v >> 8) & 255]);
  void w32(int v) =>
      b.add([v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255]);
  void w64(int v) {
    w32(v & 0xFFFFFFFF);
    w32(v >> 32);
  }

  // Cabeçalho local com extra ZIP64 e bit 3 (data descriptor).
  w32(0x04034b50);
  w16(45);
  w16(0x0008);
  w16(0);
  w16(0);
  w16(0x21);
  w32(0);
  w32(0xFFFFFFFF);
  w32(0xFFFFFFFF);
  w16(nb.length);
  w16(20);
  b.add(nb);
  w16(1);
  w16(16);
  w64(0);
  w64(0);
  b.add(data);
  // Data descriptor ZIP64.
  w32(0x08074b50);
  w32(crc);
  w64(data.length);
  w64(data.length);
  final cdOffset = b.length;
  w32(0x02014b50);
  w16(45);
  w16(45);
  w16(0x0008);
  w16(0);
  w16(0);
  w16(0x21);
  w32(crc);
  w32(0xFFFFFFFF);
  w32(0xFFFFFFFF);
  w16(nb.length);
  w16(28);
  w16(0);
  w16(0);
  w16(0);
  w32(0);
  w32(0xFFFFFFFF);
  b.add(nb);
  w16(1);
  w16(24);
  w64(data.length);
  w64(data.length);
  w64(0);
  final cdSize = b.length - cdOffset;
  final z64 = b.length;
  w32(0x06064b50);
  w64(44);
  w16(45);
  w16(45);
  w32(0);
  w32(0);
  w64(1);
  w64(1);
  w64(cdSize);
  w64(cdOffset);
  w32(0x07064b50);
  w32(0);
  w64(z64);
  w32(1);
  w32(0x06054b50);
  w16(0);
  w16(0);
  w16(0xFFFF);
  w16(0xFFFF);
  w32(0xFFFFFFFF);
  w32(0xFFFFFFFF);
  w16(0);
  return b.toBytes();
}

void main() async {
  group('crc32', () {
    test('vetores conhecidos', () {
      expect(crc32(<int>[]), 0);
      expect(crc32(_bytes('123456789')), 0xCBF43926);
      expect(crc32(_bytes('The quick brown fox jumps over the lazy dog')),
          0x414FA339);
      expect(crc32(_bytes('a')), 0xE8B7BE43);
      expect(crc32(Uint8List(32)), 0x190A55AD);
      expect(crc32('123456789'.codeUnits), 0xCBF43926);
    });
    test('incremental e com intervalo', () {
      final data = _random(100003, 1);
      final total = crc32(data);
      var c = 0;
      for (var p = 0; p < data.length; p += 7777) {
        final e = min(p + 7777, data.length);
        c = crc32(data, c, p, e);
      }
      expect(c, total);
      // Caminho genérico (List<int>) tem que bater com o slicing-by-8.
      expect(crc32(List<int>.of(data)), total);
      expect(crc32(data, 0, 5, 9), crc32(Uint8List.sublistView(data, 5, 9)));
    });
  });

  group('deflate/inflate', () {
    test('casos pequenos em todos os níveis', () {
      final cases = <String, Uint8List>{
        'vazio': Uint8List(0),
        '1 byte': Uint8List.fromList([42]),
        '2 bytes': Uint8List.fromList([0, 0]),
        '3 iguais': Uint8List.fromList([7, 7, 7]),
        'texto': _bytes('abracadabra abracadabra abracadabra!'),
        'zeros 300': Uint8List(300),
        'zeros 70000': Uint8List(70000),
      };
      for (final e in cases.entries) {
        for (var level = 0; level <= 9; level++) {
          _roundTrip(e.value, level, e.key);
        }
      }
    });
    test('dados aleatórios (incompressíveis)', () {
      for (final n in [100, 65535, 65536, 200000]) {
        final data = _random(n, n);
        for (final level in [0, 1, 6, 9]) {
          final z = deflateRaw(data, level: level);
          expectTrue(z.length <= n + 5 * (n ~/ 16384 + 1) + 8,
              'expansão excessiva: ${z.length} para $n');
          _roundTrip(data, level, 'aleatório $n');
        }
      }
    });
    test('textos repetitivos e mistos', () {
      final sb = StringBuffer();
      for (var i = 0; i < 20000; i++) {
        sb.write('linha $i: lorem ipsum dolor sit amet ${i % 17}\n');
      }
      final text = _bytes(sb.toString());
      for (var level = 1; level <= 9; level++) {
        _roundTrip(text, level, 'texto');
      }
      // Mistura de trechos aleatórios e repetitivos.
      final mixed = BytesBuilder()
        ..add(_random(5000, 9))
        ..add(text.sublist(0, 50000))
        ..add(_random(40000, 10))
        ..add(Uint8List(100000))
        ..add(text.sublist(100000, 150000));
      for (final level in [1, 3, 4, 6, 9]) {
        _roundTrip(mixed.toBytes(), level, 'misto');
      }
    });
    test('XML sintético de 5 MB', () {
      final xml = _syntheticXml(5 * 1024 * 1024, 3);
      for (final level in [1, 6, 9]) {
        final z = deflateRaw(xml, level: level);
        final ref = ZLibCodec(raw: true, level: level).encode(xml);
        expectTrue(z.length <= ref.length * 1.05,
            'nível $level: ${z.length} bytes vs zlib ${ref.length}');
        expectTrue(_sameBytes(inflateRaw(z, expectedSize: xml.length), xml),
            'ida e volta nível $level');
        expectTrue(
            _sameBytes(Uint8List.fromList(ZLibCodec(raw: true).decode(z)), xml),
            'zlib do SDK lendo nível $level');
      }
    });
    test('inflate de fluxos gerados pelo zlib do SDK', () {
      final inputs = [
        Uint8List(0),
        _bytes('x'),
        _random(70000, 5),
        _syntheticXml(300000, 7),
      ];
      for (final data in inputs) {
        for (var level = 0; level <= 9; level++) {
          final z = Uint8List.fromList(
              ZLibCodec(raw: true, level: level).encode(data));
          expectTrue(_sameBytes(inflateRaw(z), data),
              'nível $level, ${data.length} bytes');
          expectTrue(
              _sameBytes(inflateRaw(z, expectedSize: data.length), data));
        }
      }
      // Com estratégia de Huffman fixo / RLE.
      final xml = _syntheticXml(200000, 8);
      for (final strategy in [
        ZLibOption.strategyFixed,
        ZLibOption.strategyHuffmanOnly,
        ZLibOption.strategyRle,
        ZLibOption.strategyFiltered,
      ]) {
        final z = Uint8List.fromList(
            ZLibCodec(raw: true, strategy: strategy).encode(xml));
        expectTrue(_sameBytes(inflateRaw(z), xml), 'estratégia $strategy');
      }
    });
    test('expectedSize errado ainda funciona', () {
      final data = _syntheticXml(100000, 2);
      final z = deflateRaw(data);
      expectTrue(_sameBytes(inflateRaw(z, expectedSize: 10), data));
      expectTrue(_sameBytes(inflateRaw(z, expectedSize: 1 << 20), data));
      expectTrue(_sameBytes(inflateRaw(z, expectedSize: 0), data));
    });
    test('start/end', () {
      final data = _bytes('conteúdo ' * 1000);
      final z = deflateRaw(data);
      final padded = Uint8List(z.length + 20)..setRange(7, 7 + z.length, z);
      expectTrue(
          _sameBytes(inflateRaw(padded, start: 7, end: 7 + z.length), data));
    });
    test('dados corrompidos lançam FormatException', () {
      final data = _syntheticXml(50000, 4);
      final z = deflateRaw(data);
      void expectFormat(Uint8List bad, String what) {
        try {
          inflateRaw(bad);
        } on FormatException {
          return;
        }
        throw TestFailure('esperava FormatException: $what');
      }

      expectFormat(Uint8List.sublistView(z, 0, z.length ~/ 2), 'truncado');
      expectFormat(Uint8List(0), 'vazio');
      expectFormat(Uint8List.fromList([0x07]), 'tipo de bloco 3');
      expectFormat(Uint8List.fromList([0x01, 0x05, 0x00, 0x00, 0x00]),
          'LEN/NLEN inconsistentes');
      expectFormat(Uint8List.fromList([0x01, 0x05, 0x00, 0xFA, 0xFF, 1, 2]),
          'stored truncado');
      // Distância antes do início: Huffman fixo, comprimento 3, distância 1
      // logo no começo.
      expectFormat(
          Uint8List.fromList([0x03, 0x02, 0x00, 0x00]), 'distância inválida');
      // Bytes aleatórios: tem que lançar FormatException (e não outro erro
      // nem laço infinito) ou, raramente, decodificar algo.
      final r = Random(99);
      for (var i = 0; i < 300; i++) {
        final bad = Uint8List.fromList(z);
        for (var k = 0; k < 4; k++) {
          bad[r.nextInt(bad.length)] ^= 1 << r.nextInt(8);
        }
        try {
          inflateRaw(bad);
        } on FormatException {
          // esperado
        }
      }
    });
  });

  group('zip', () {
    test('isZip', () {
      expectTrue(ZipArchive.isZip(Uint8List.fromList([0x50, 0x4B, 3, 4, 0])));
      expectTrue(ZipArchive.isZip(Uint8List.fromList([0x50, 0x4B, 5, 6])));
      expectTrue(!ZipArchive.isZip(Uint8List.fromList([0x50, 0x4B, 7, 8])));
      expectTrue(!ZipArchive.isZip(Uint8List(2)));
    });
    test('ZipWriter -> ZipArchive', () {
      final when = DateTime(2024, 5, 17, 13, 45, 30);
      final big = _syntheticXml(400000, 11);
      final w = ZipWriter()
        ..addFile('mimetype',
            _bytes('application/vnd.oasis.opendocument.spreadsheet'),
            compress: false, lastModified: when)
        ..addString('content.xml', '\uFEFF<a>olá</a>')
        ..addFile('dados/grande.xml', big, level: 9, lastModified: when)
        ..addFile('aleatório/ção.bin', _random(5000, 3))
        ..addFile('vazio.txt', Uint8List(0))
        ..addFile('pasta/', Uint8List(0), compress: false);
      final zip = w.finish();
      expectTrue(ZipArchive.isZip(zip));

      // mimetype: primeira entrada, stored, sem campo extra.
      expect(zip[8], 0, reason: 'método do mimetype');
      expect(zip[26] | (zip[27] << 8), 8);
      expect(zip[28] | (zip[29] << 8), 0, reason: 'extra field do mimetype');
      expect(ascii.decode(zip.sublist(30, 38)), 'mimetype');
      expect(ascii.decode(zip.sublist(38, 38 + 46)),
          'application/vnd.oasis.opendocument.spreadsheet');

      final a = ZipArchive.decode(zip);
      expect(a.entries.map((e) => e.name).toList(), [
        'mimetype',
        'content.xml',
        'dados/grande.xml',
        'aleatório/ção.bin',
        'vazio.txt',
        'pasta/',
      ]);
      expect(a.entries[0].method, 0);
      expect(a.entries[0].lastModified, when);
      expect(a.find('content.xml')!.text, '<a>olá</a>');
      final g = a.find('dados/grande.xml')!;
      expect(g.method, 8);
      expectTrue(_sameBytes(g.content, big));
      expect(g.crc32, crc32(big));
      expectTrue(g.compressedSize < big.length ~/ 3);
      expect(a.find('aleatório/ção.bin')!.method, 0,
          reason: 'incompressível deve ficar stored');
      expectTrue(
          _sameBytes(a.find('aleatório/ção.bin')!.content, _random(5000, 3)));
      expect(a.find('vazio.txt')!.content.length, 0);
      expectTrue(a.find('pasta/')!.isDirectory);
      expectTrue(!a.find('vazio.txt')!.isDirectory);
      // Buscas tolerantes.
      expectTrue(a.contains('CONTENT.XML'));
      expectTrue(a.contains('/dados/grande.xml'));
      expectTrue(a.contains(r'Dados\Grande.xml'));
      expectTrue(!a.contains('nada.xml'));
      expect(a.find(r'\aleatório\ção.bin')?.name, 'aleatório/ção.bin');
      _externalValidate(zip, 'writer');
    });
    test('CRC incorreto lança FormatException', () {
      final w = ZipWriter()..addString('a.txt', 'conteúdo ' * 100);
      final zip = w.finish();
      final a = ZipArchive.decode(zip);
      final e = a.entries.single;
      // Corrompe o CRC no diretório central e relê.
      final cd = zip.length - 22 - (46 + 5);
      expect(zip[cd] | (zip[cd + 1] << 8), 0x4b50);
      zip[cd + 16] ^= 0xFF;
      final bad = ZipArchive.decode(zip).entries.single;
      expectThrows(() => bad.content, 'CRC');
      expect(e.text, 'conteúdo ' * 100);
    });
    test('ZIP64 e data descriptor (montado à mão)', () {
      final data = _bytes('dados em um zip64');
      final a = ZipArchive.decode(_handmadeZip64('x/y.txt', data));
      expect(a.entries.length, 1);
      final e = a.entries.single;
      expect(e.name, 'x/y.txt');
      expect(e.uncompressedSize, data.length);
      expect(e.text, 'dados em um zip64');
    });
    test('dados antes do ZIP (prefixo)', () {
      final w = ZipWriter()..addString('a.txt', 'abc');
      final zip = w.finish();
      final padded = Uint8List(zip.length + 100)
        ..setRange(100, 100 + zip.length, zip);
      expect(ZipArchive.decode(padded).find('a.txt')!.text, 'abc');
    });
    test('nomes CP437 sem bit 11', () {
      final w = ZipWriter()..addString('x.txt', 'ok');
      final zip = w.finish();
      // Troca o nome "x" por 0x87 (ç em CP437) no local e no central.
      zip[30] = 0x87;
      final cd = zip.length - 22 - (46 + 5);
      zip[cd + 46] = 0x87;
      expect(ZipArchive.decode(zip).entries.single.name, 'ç.txt');
    });
    test('arquivo inválido lança FormatException', () {
      expectThrows(() => ZipArchive.decode(Uint8List(10)));
      expectThrows(() => ZipArchive.decode(_random(1000, 1)));
    });
  });

  group('ODS de amostra', () {
    final file = File(_odsPath);
    if (!file.existsSync()) {
      stdout
          .writeln('AVISO: $_odsPath não encontrado; testes do ODS ignorados');
      return;
    }
    test('lê todas as entradas com CRC correto', () {
      final bytes = file.readAsBytesSync();
      final a = ZipArchive.decode(bytes);
      expect(a.entries.first.name, 'mimetype');
      expect(a.entries.first.text,
          'application/vnd.oasis.opendocument.spreadsheet');
      expectTrue(a.entries.length >= 8);
      for (final e in a.entries) {
        final c = e.content; // confere CRC e tamanho
        expect(c.length, e.uncompressedSize, reason: e.name);
      }
      final content = a.find('content.xml')!;
      expect(content.method, 8);
      expectTrue(content.uncompressedSize > 8000000);
      expectTrue(content.text.contains('office:document-content'));
      expectTrue(a.contains('META-INF/manifest.xml'));
      final png = a.entries.firstWhere((e) => e.name.startsWith('Pictures/'));
      expect(png.content.sublist(1, 4), ascii.encode('PNG'));
      // Confere contra o zlib do SDK.
      expectTrue(_sameBytes(content.content,
          Uint8List.fromList(ZLibCodec(raw: true).decode(content.rawData))));
    });
    test('copia todas as entradas com addEntry e relê', () {
      final bytes = file.readAsBytesSync();
      final a = ZipArchive.decode(bytes);
      final w = ZipWriter();
      for (final e in a.entries) {
        w.addEntry(e);
      }
      final zip = w.finish();
      final b = ZipArchive.decode(zip);
      expect(b.entries.length, a.entries.length);
      // mimetype primeiro, stored e sem extra field.
      expect(zip[8], 0);
      expect(zip[28] | (zip[29] << 8), 0);
      for (var i = 0; i < a.entries.length; i++) {
        final x = a.entries[i];
        final y = b.entries[i];
        expect(y.name, x.name);
        expect(y.method, x.method);
        expect(y.crc32, x.crc32);
        expect(y.compressedSize, x.compressedSize);
        expect(y.uncompressedSize, x.uncompressedSize);
        expect(y.lastModified, x.lastModified);
        expectTrue(_sameBytes(y.rawData, x.rawData), x.name);
        expectTrue(_sameBytes(y.content, x.content), x.name);
      }
      _externalValidate(zip, 'ods_copia');
    });
    test('recomprime content.xml e grava ODS novo', () {
      final a = ZipArchive.decode(file.readAsBytesSync());
      final w = ZipWriter();
      for (final e in a.entries) {
        if (e.name == 'content.xml') {
          w.addFile(e.name, e.content);
        } else if (e.name == 'mimetype') {
          w.addFile(e.name, e.content, compress: false);
        } else {
          w.addEntry(e, name: e.name);
        }
      }
      final zip = w.finish();
      final b = ZipArchive.decode(zip);
      expectTrue(_sameBytes(
          b.find('content.xml')!.content, a.find('content.xml')!.content));
      _externalValidate(zip, 'ods_recomprimido');
    });
  });

  await runTests();
}
