/// Leitura e escrita de arquivos ZIP (inclusive ZIP64), sem dependências.
///
/// A leitura é feita pelo diretório central; os dados de cada entrada só são
/// descomprimidos quando [ZipEntry.content] é acessado. A escrita aceita
/// copiar entradas de outro arquivo sem recomprimi-las ([ZipWriter.addEntry]).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'crc32.dart' as crc;
import 'deflate.dart';
import 'inflate.dart';

const int _sigLocal = 0x04034b50;
const int _sigCentral = 0x02014b50;
const int _sigEocd = 0x06054b50;
const int _sigZip64Eocd = 0x06064b50;
const int _sigZip64Locator = 0x07064b50;

const int _flagEncrypted = 0x0001;
const int _flagDataDescriptor = 0x0008;
const int _flagUtf8 = 0x0800;

const int _max32 = 0xFFFFFFFF;
const int _max16 = 0xFFFF;
const int _two32 = 0x100000000;

int _u16(Uint8List b, int p) => b[p] | (b[p + 1] << 8);

int _u32(Uint8List b, int p) =>
    (b[p] | (b[p + 1] << 8) | (b[p + 2] << 16)) + b[p + 3] * 0x1000000;

/// Lê um inteiro de 64 bits sem usar deslocamentos acima de 32 bits (seguro na
/// web até 2^53).
int _u64(Uint8List b, int p) => _u32(b, p) + _u32(b, p + 4) * _two32;

void _w16(Uint8List b, int p, int v) {
  b[p] = v;
  b[p + 1] = v >> 8;
}

void _w32(Uint8List b, int p, int v) {
  b[p] = v;
  b[p + 1] = v >> 8;
  b[p + 2] = v >> 16;
  b[p + 3] = v >> 24;
}

void _w64(Uint8List b, int p, int v) {
  _w32(b, p, v % _two32);
  _w32(b, p + 4, v ~/ _two32);
}

/// Metade superior (0x80..0xFF) da página de código 437 (IBM PC).
const String _cp437High = 'ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»'
    '░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀'
    'αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■ ';

/// Decodifica um nome de entrada. Com o bit 11 ligado é UTF-8; sem ele,
/// tenta UTF-8 estrito (muitos programas gravam UTF-8 sem o bit) e, se
/// falhar, usa CP437, a codificação definida pela especificação.
String _decodeName(Uint8List b, bool utf8Flag) {
  var ascii = true;
  for (var i = 0; i < b.length; i++) {
    if (b[i] >= 0x80) {
      ascii = false;
      break;
    }
  }
  if (ascii) return String.fromCharCodes(b);
  if (utf8Flag) return utf8.decode(b, allowMalformed: true);
  try {
    return utf8.decode(b);
  } on FormatException {
    final sb = StringBuffer();
    for (var i = 0; i < b.length; i++) {
      final c = b[i];
      sb.writeCharCode(c < 0x80 ? c : _cp437High.codeUnitAt(c - 0x80));
    }
    return sb.toString();
  }
}

DateTime? _fromDos(int time, int date) {
  if (date == 0) return null;
  final year = 1980 + ((date >> 9) & 0x7f);
  final month = (date >> 5) & 0x0f;
  final day = date & 0x1f;
  if (month < 1 || month > 12 || day < 1) return null;
  return DateTime(year, month, day, (time >> 11) & 0x1f, (time >> 5) & 0x3f,
      (time & 0x1f) * 2);
}

int _dosTime(DateTime t) => (t.hour << 11) | (t.minute << 5) | (t.second >> 1);

int _dosDate(DateTime t) {
  var y = t.year;
  if (y < 1980) return (0 << 9) | (1 << 5) | 1;
  if (y > 2107) y = 2107;
  return ((y - 1980) << 9) | (t.month << 5) | t.day;
}

/// Uma entrada (arquivo ou diretório) de um arquivo ZIP.
class ZipEntry {
  /// Caminho da entrada, com `/` como separador.
  final String name;

  /// Método de compressão: 0 = stored, 8 = deflate.
  final int method;

  /// CRC-32 dos dados descomprimidos.
  final int crc32;

  /// Tamanho dos dados comprimidos, em bytes.
  final int compressedSize;

  /// Tamanho dos dados descomprimidos, em bytes.
  final int uncompressedSize;

  final int _flags;
  final int _dosTimeValue;
  final int _dosDateValue;
  final int _versionMadeBy;
  final int _versionNeeded;
  final int _externalAttributes;

  /// Origem dos bytes comprimidos: `_src[_dataStart : _dataStart + compressedSize]`.
  final Uint8List _src;
  final int _dataStart;

  Uint8List? _raw;
  Uint8List? _content;

  ZipEntry._({
    required this.name,
    required this.method,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required int flags,
    required int dosTime,
    required int dosDate,
    required int versionMadeBy,
    required int versionNeeded,
    required int externalAttributes,
    required Uint8List src,
    required int dataStart,
    Uint8List? content,
  })  : _flags = flags,
        _dosTimeValue = dosTime,
        _dosDateValue = dosDate,
        _versionMadeBy = versionMadeBy,
        _versionNeeded = versionNeeded,
        _externalAttributes = externalAttributes,
        _src = src,
        _dataStart = dataStart,
        _content = content;

  /// Data de modificação (horário local, resolução de 2 s, formato MS-DOS).
  DateTime? get lastModified => _fromDos(_dosTimeValue, _dosDateValue);

  /// `true` se a entrada é um diretório (nome terminado em `/`).
  bool get isDirectory =>
      name.endsWith('/') ||
      name.endsWith('\\') ||
      (uncompressedSize == 0 &&
          (_versionMadeBy >> 8) == 0 &&
          (_externalAttributes & 0x10) != 0);

  /// Os bytes comprimidos, exatamente como estão no arquivo (sem cópia).
  Uint8List get rawData => _raw ??=
      Uint8List.sublistView(_src, _dataStart, _dataStart + compressedSize);

  /// O conteúdo descomprimido. É calculado no primeiro acesso e guardado em
  /// cache; o CRC-32 e o tamanho são conferidos ([FormatException] se não
  /// baterem). Para entradas stored é uma visão dos bytes do arquivo.
  Uint8List get content {
    final cached = _content;
    if (cached != null) return cached;
    if ((_flags & _flagEncrypted) != 0) {
      throw FormatException('Entrada ZIP criptografada não suportada: $name');
    }
    final Uint8List data;
    if (method == 0) {
      data = rawData;
    } else if (method == 8) {
      data = inflateRaw(_src,
          start: _dataStart,
          end: _dataStart + compressedSize,
          expectedSize: uncompressedSize);
    } else {
      throw FormatException(
          'Método de compressão ZIP não suportado ($method): $name');
    }
    if (data.length != uncompressedSize) {
      throw FormatException('Tamanho incorreto na entrada ZIP $name: '
          'esperado $uncompressedSize, obtido ${data.length}');
    }
    if (crc.crc32(data) != crc32) {
      throw FormatException('CRC-32 incorreto na entrada ZIP $name');
    }
    return _content = data;
  }

  /// O conteúdo decodificado como UTF-8 (sem BOM; sequências inválidas viram
  /// U+FFFD).
  String get text {
    var c = content;
    if (c.length >= 3 && c[0] == 0xEF && c[1] == 0xBB && c[2] == 0xBF) {
      c = Uint8List.sublistView(c, 3);
    }
    return utf8.decode(c, allowMalformed: true);
  }

  @override
  String toString() => 'ZipEntry($name, método $method, '
      '$compressedSize -> $uncompressedSize bytes)';
}

/// Um arquivo ZIP lido em memória.
class ZipArchive {
  /// As entradas, na ordem do diretório central.
  final List<ZipEntry> entries;

  Map<String, ZipEntry>? _byName;
  Map<String, ZipEntry>? _byNormalized;

  ZipArchive._(this.entries);

  /// `true` se [bytes] começa com a assinatura de um ZIP (`PK\x03\x04`) ou de
  /// um ZIP vazio (`PK\x05\x06`).
  static bool isZip(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) return false;
    return (bytes[2] == 3 && bytes[3] == 4) || (bytes[2] == 5 && bytes[3] == 6);
  }

  /// Lê um arquivo ZIP a partir do diretório central. Lança
  /// [FormatException] se a estrutura estiver inválida.
  static ZipArchive decode(Uint8List bytes) {
    final len = bytes.length;
    if (len < 22) {
      throw const FormatException('Arquivo ZIP inválido: pequeno demais');
    }
    // Localiza o registro "end of central directory" (pode haver comentário).
    var eocd = -1;
    final minPos = len - 22 - 0xffff < 0 ? 0 : len - 22 - 0xffff;
    for (var i = len - 22; i >= minPos; i--) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4B &&
          bytes[i + 2] == 5 &&
          bytes[i + 3] == 6 &&
          i + 22 + _u16(bytes, i + 20) <= len) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) {
      throw const FormatException(
          'Arquivo ZIP inválido: diretório central não encontrado');
    }
    var count = _u16(bytes, eocd + 10);
    var cdSize = _u32(bytes, eocd + 12);
    var cdOffset = _u32(bytes, eocd + 16);
    var cdEnd = eocd; // onde o diretório central deveria terminar
    if (count == _max16 || cdSize == _max32 || cdOffset == _max32) {
      final loc = eocd - 20;
      if (loc >= 0 && _u32(bytes, loc) == _sigZip64Locator) {
        final z = _u64(bytes, loc + 8);
        if (z >= 0 && z + 56 <= len && _u32(bytes, z) == _sigZip64Eocd) {
          count = _u64(bytes, z + 32);
          cdSize = _u64(bytes, z + 40);
          cdOffset = _u64(bytes, z + 48);
          cdEnd = z;
        } else {
          // Dados prefixados: procura o registro ZIP64 logo antes do locator.
          final z2 = loc - 56;
          if (z2 >= 0 && _u32(bytes, z2) == _sigZip64Eocd) {
            count = _u64(bytes, z2 + 32);
            cdSize = _u64(bytes, z2 + 40);
            cdOffset = _u64(bytes, z2 + 48);
            cdEnd = z2;
          }
        }
      }
    }
    // Tolera bytes antes do ZIP (ex.: executável autoextraível): os
    // deslocamentos são relativos ao início do ZIP, não do buffer.
    var shift = 0;
    if (count > 0 &&
        (cdOffset + 4 > len || _u32(bytes, cdOffset) != _sigCentral)) {
      shift = cdEnd - cdSize - cdOffset;
      final p = cdOffset + shift;
      if (p < 0 || p + 4 > len || _u32(bytes, p) != _sigCentral) {
        throw const FormatException(
            'Arquivo ZIP inválido: diretório central corrompido');
      }
    }

    final entries = <ZipEntry>[];
    var p = cdOffset + shift;
    for (var n = 0;; n++) {
      if (p + 46 > len || _u32(bytes, p) != _sigCentral) {
        if (n >= count) break;
        throw const FormatException(
            'Arquivo ZIP inválido: registro do diretório central corrompido');
      }
      // Depois da quantidade declarada só continua se ainda houver registros
      // (alguns geradores gravam a contagem módulo 65536 sem usar ZIP64).
      final madeBy = _u16(bytes, p + 4);
      final needed = _u16(bytes, p + 6);
      final flags = _u16(bytes, p + 8);
      final method = _u16(bytes, p + 10);
      final time = _u16(bytes, p + 12);
      final date = _u16(bytes, p + 14);
      final crcValue = _u32(bytes, p + 16);
      var csize = _u32(bytes, p + 20);
      var usize = _u32(bytes, p + 24);
      final nameLen = _u16(bytes, p + 28);
      final extraLen = _u16(bytes, p + 30);
      final commentLen = _u16(bytes, p + 32);
      final extAttr = _u32(bytes, p + 38);
      var localOffset = _u32(bytes, p + 42);
      final nameStart = p + 46;
      final extraStart = nameStart + nameLen;
      final next = extraStart + extraLen + commentLen;
      if (next > len) {
        throw const FormatException(
            'Arquivo ZIP inválido: diretório central truncado');
      }
      final nameBytes = Uint8List.sublistView(bytes, nameStart, extraStart);
      var name = _decodeName(nameBytes, (flags & _flagUtf8) != 0);

      // Campos extras: ZIP64 (0x0001) e nome Unicode do Info-ZIP (0x7075).
      var q = extraStart;
      final extraEnd = extraStart + extraLen;
      while (q + 4 <= extraEnd) {
        final id = _u16(bytes, q);
        final size = _u16(bytes, q + 2);
        final ds = q + 4;
        final de = ds + size;
        if (de > extraEnd) break;
        if (id == 0x0001) {
          var r = ds;
          if (usize == _max32 && r + 8 <= de) {
            usize = _u64(bytes, r);
            r += 8;
          }
          if (csize == _max32 && r + 8 <= de) {
            csize = _u64(bytes, r);
            r += 8;
          }
          if (localOffset == _max32 && r + 8 <= de) {
            localOffset = _u64(bytes, r);
            r += 8;
          }
        } else if (id == 0x7075 &&
            size >= 5 &&
            bytes[ds] == 1 &&
            (flags & _flagUtf8) == 0 &&
            _u32(bytes, ds + 1) == crc.crc32(nameBytes)) {
          name = utf8.decode(Uint8List.sublistView(bytes, ds + 5, de),
              allowMalformed: true);
        }
        q = de;
      }

      // Cabeçalho local: só interessa para achar o início dos dados (os
      // tamanhos valem os do diretório central, o que torna os data
      // descriptors irrelevantes).
      final lh = localOffset + shift;
      if (lh < 0 || lh + 30 > len || _u32(bytes, lh) != _sigLocal) {
        throw FormatException(
            'Arquivo ZIP inválido: cabeçalho local corrompido em $name');
      }
      final dataStart = lh + 30 + _u16(bytes, lh + 26) + _u16(bytes, lh + 28);
      if (dataStart + csize > len) {
        throw FormatException('Arquivo ZIP inválido: dados truncados em $name');
      }
      entries.add(ZipEntry._(
        name: name,
        method: method,
        crc32: crcValue,
        compressedSize: csize,
        uncompressedSize: usize,
        flags: flags,
        dosTime: time,
        dosDate: date,
        versionMadeBy: madeBy,
        versionNeeded: needed,
        externalAttributes: extAttr,
        src: bytes,
        dataStart: dataStart,
      ));
      p = next;
    }
    return ZipArchive._(entries);
  }

  static String _normalize(String name) {
    var s = name.replaceAll('\\', '/').toLowerCase();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  /// Procura uma entrada pelo nome. Primeiro compara exatamente; se não
  /// achar, compara sem diferenciar maiúsculas/minúsculas, tratando `\` como
  /// `/` e ignorando `/` no início.
  ZipEntry? find(String name) {
    final byName = _byName ??= () {
      final m = <String, ZipEntry>{};
      for (final e in entries) {
        m.putIfAbsent(e.name, () => e);
      }
      return m;
    }();
    final exact = byName[name];
    if (exact != null) return exact;
    final byNorm = _byNormalized ??= () {
      final m = <String, ZipEntry>{};
      for (final e in entries) {
        m.putIfAbsent(_normalize(e.name), () => e);
      }
      return m;
    }();
    return byNorm[_normalize(name)];
  }

  /// `true` se [find] encontra uma entrada com esse nome.
  bool contains(String name) => find(name) != null;
}

/// Monta um arquivo ZIP em memória. A ordem das entradas é a ordem de
/// inclusão (importante no ODS, em que `mimetype` deve vir primeiro, stored e
/// sem campo extra).
class ZipWriter {
  final List<ZipEntry> _entries = [];

  /// Adiciona um arquivo. Com [compress], usa DEFLATE no nível [level], mas
  /// grava stored se a compressão não reduzir o tamanho. Os bytes de [data]
  /// não são copiados: não os altere antes de [finish].
  void addFile(String name, Uint8List data,
      {bool compress = true, int level = 6, DateTime? lastModified}) {
    final crcValue = crc.crc32(data);
    var method = 0;
    var raw = data;
    if (compress && level > 0 && data.isNotEmpty) {
      final z = deflateRaw(data, level: level);
      if (z.length < data.length) {
        method = 8;
        raw = z;
      }
    }
    final t = lastModified ?? DateTime.now();
    final isDir = name.endsWith('/');
    _entries.add(ZipEntry._(
      name: name,
      method: method,
      crc32: crcValue,
      compressedSize: raw.length,
      uncompressedSize: data.length,
      flags: 0,
      dosTime: _dosTime(t),
      dosDate: _dosDate(t),
      versionMadeBy: 20,
      versionNeeded: method == 8 ? 20 : 10,
      externalAttributes: isDir ? 0x10 : 0,
      src: raw,
      dataStart: 0,
      content: data,
    ));
  }

  /// Adiciona um texto codificado em UTF-8 (sem BOM).
  void addString(String name, String content,
      {bool compress = true, int level = 6}) {
    addFile(name, utf8.encode(content), compress: compress, level: level);
  }

  /// Copia [entry] (normalmente de outro [ZipArchive]) sem recomprimir:
  /// reaproveita os bytes comprimidos, o CRC, os tamanhos e a data. [name]
  /// permite renomear a entrada.
  void addEntry(ZipEntry entry, {String? name}) {
    _entries.add(ZipEntry._(
      name: name ?? entry.name,
      method: entry.method,
      crc32: entry.crc32,
      compressedSize: entry.compressedSize,
      uncompressedSize: entry.uncompressedSize,
      // Mantém criptografia e opções do deflate; o restante é recalculado.
      flags: entry._flags & 0x0007,
      dosTime: entry._dosTimeValue,
      dosDate: entry._dosDateValue,
      versionMadeBy: entry._versionMadeBy,
      versionNeeded: entry._versionNeeded,
      externalAttributes: entry._externalAttributes,
      src: entry._src,
      dataStart: entry._dataStart,
      content: entry._content,
    ));
  }

  /// Gera o arquivo ZIP: cabeçalhos locais + dados, diretório central e
  /// registro final (ZIP64 só quando algum valor não cabe em 32/16 bits).
  Uint8List finish() {
    final n = _entries.length;
    final names = List<Uint8List>.filled(n, Uint8List(0));
    final utf8Names = List<bool>.filled(n, false);
    final offsets = List<int>.filled(n, 0);
    var pos = 0;
    var cdSize = 0;
    for (var i = 0; i < n; i++) {
      final e = _entries[i];
      final nb = utf8.encode(e.name);
      names[i] = nb;
      var nonAscii = false;
      for (var k = 0; k < nb.length; k++) {
        if (nb[k] >= 0x80) {
          nonAscii = true;
          break;
        }
      }
      utf8Names[i] = nonAscii;
      offsets[i] = pos;
      final big = e.compressedSize >= _max32 || e.uncompressedSize >= _max32;
      pos += 30 + nb.length + (big ? 20 : 0) + e.compressedSize;
      var k64 = 0;
      if (e.uncompressedSize >= _max32) k64++;
      if (e.compressedSize >= _max32) k64++;
      if (offsets[i] >= _max32) k64++;
      cdSize += 46 + nb.length + (k64 > 0 ? 4 + 8 * k64 : 0);
    }
    final cdOffset = pos;
    final zip64 = n >= _max16 || cdOffset >= _max32 || cdSize >= _max32;
    final total = cdOffset + cdSize + (zip64 ? 56 + 20 : 0) + 22;
    final out = Uint8List(total);

    // Cabeçalhos locais e dados.
    for (var i = 0; i < n; i++) {
      final e = _entries[i];
      final nb = names[i];
      var p = offsets[i];
      final big = e.compressedSize >= _max32 || e.uncompressedSize >= _max32;
      final flags = e._flags | (utf8Names[i] ? _flagUtf8 : 0);
      var needed = e._versionNeeded;
      if (big && needed < 45) needed = 45;
      _w32(out, p, _sigLocal);
      _w16(out, p + 4, needed);
      _w16(out, p + 6, flags & ~_flagDataDescriptor);
      _w16(out, p + 8, e.method);
      _w16(out, p + 10, e._dosTimeValue);
      _w16(out, p + 12, e._dosDateValue);
      _w32(out, p + 14, e.crc32);
      _w32(out, p + 18, big ? _max32 : e.compressedSize);
      _w32(out, p + 22, big ? _max32 : e.uncompressedSize);
      _w16(out, p + 26, nb.length);
      _w16(out, p + 28, big ? 20 : 0);
      p += 30;
      out.setRange(p, p + nb.length, nb);
      p += nb.length;
      if (big) {
        _w16(out, p, 0x0001);
        _w16(out, p + 2, 16);
        _w64(out, p + 4, e.uncompressedSize);
        _w64(out, p + 12, e.compressedSize);
        p += 20;
      }
      out.setRange(p, p + e.compressedSize, e._src, e._dataStart);
    }

    // Diretório central.
    var p = cdOffset;
    for (var i = 0; i < n; i++) {
      final e = _entries[i];
      final nb = names[i];
      final off = offsets[i];
      final bigU = e.uncompressedSize >= _max32;
      final bigC = e.compressedSize >= _max32;
      final bigO = off >= _max32;
      final k64 = (bigU ? 1 : 0) + (bigC ? 1 : 0) + (bigO ? 1 : 0);
      final flags = e._flags | (utf8Names[i] ? _flagUtf8 : 0);
      var needed = e._versionNeeded;
      var madeBy = e._versionMadeBy;
      if (k64 > 0) {
        if (needed < 45) needed = 45;
        if ((madeBy & 0xff) < 45) madeBy = (madeBy & 0xff00) | 45;
      }
      _w32(out, p, _sigCentral);
      _w16(out, p + 4, madeBy);
      _w16(out, p + 6, needed);
      _w16(out, p + 8, flags & ~_flagDataDescriptor);
      _w16(out, p + 10, e.method);
      _w16(out, p + 12, e._dosTimeValue);
      _w16(out, p + 14, e._dosDateValue);
      _w32(out, p + 16, e.crc32);
      _w32(out, p + 20, bigC ? _max32 : e.compressedSize);
      _w32(out, p + 24, bigU ? _max32 : e.uncompressedSize);
      _w16(out, p + 28, nb.length);
      _w16(out, p + 30, k64 > 0 ? 4 + 8 * k64 : 0);
      _w16(out, p + 32, 0); // comentário
      _w16(out, p + 34, 0); // disco
      _w16(out, p + 36, 0); // atributos internos
      _w32(out, p + 38, e._externalAttributes);
      _w32(out, p + 42, bigO ? _max32 : off);
      p += 46;
      out.setRange(p, p + nb.length, nb);
      p += nb.length;
      if (k64 > 0) {
        _w16(out, p, 0x0001);
        _w16(out, p + 2, 8 * k64);
        p += 4;
        if (bigU) {
          _w64(out, p, e.uncompressedSize);
          p += 8;
        }
        if (bigC) {
          _w64(out, p, e.compressedSize);
          p += 8;
        }
        if (bigO) {
          _w64(out, p, off);
          p += 8;
        }
      }
    }

    if (zip64) {
      final z = p;
      _w32(out, p, _sigZip64Eocd);
      _w64(out, p + 4, 44); // tamanho do restante do registro
      _w16(out, p + 12, 45);
      _w16(out, p + 14, 45);
      _w32(out, p + 16, 0);
      _w32(out, p + 20, 0);
      _w64(out, p + 24, n);
      _w64(out, p + 32, n);
      _w64(out, p + 40, cdSize);
      _w64(out, p + 48, cdOffset);
      p += 56;
      _w32(out, p, _sigZip64Locator);
      _w32(out, p + 4, 0);
      _w64(out, p + 8, z);
      _w32(out, p + 16, 1);
      p += 20;
    }
    _w32(out, p, _sigEocd);
    _w16(out, p + 4, 0);
    _w16(out, p + 6, 0);
    _w16(out, p + 8, n >= _max16 ? _max16 : n);
    _w16(out, p + 10, n >= _max16 ? _max16 : n);
    _w32(out, p + 12, zip64 && cdSize >= _max32 ? _max32 : cdSize);
    _w32(out, p + 16, zip64 && cdOffset >= _max32 ? _max32 : cdOffset);
    _w16(out, p + 20, 0);
    return out;
  }
}
