/// CRC-32 (IEEE 802.3, polinômio refletido 0xEDB88320) — o mesmo do zlib,
/// do ZIP e do PNG.
///
/// Implementação "slicing-by-8": oito tabelas de 256 entradas permitem
/// processar 8 bytes por iteração com 8 consultas independentes.
library;

import 'dart:typed_data';

/// Oito tabelas de 256 entradas, concatenadas (tabela k começa em k * 256).
final Uint32List _tables = _buildTables();

Uint32List _buildTables() {
  final t = Uint32List(8 * 256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    t[n] = c;
  }
  for (var n = 0; n < 256; n++) {
    var c = t[n];
    for (var k = 1; k < 8; k++) {
      c = t[c & 0xff] ^ (c >>> 8);
      t[k * 256 + n] = c;
    }
  }
  return t;
}

/// Calcula o CRC-32 de `data[start:end]`.
///
/// É incremental: passar em [crc] o resultado de uma chamada anterior continua
/// o cálculo, ou seja, `crc32(b, crc32(a)) == crc32(a + b)`.
int crc32(List<int> data, [int crc = 0, int start = 0, int? end]) {
  end = RangeError.checkValidRange(start, end, data.length);
  final t = _tables;
  var c = (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  var i = start;
  if (data is Uint8List) return _crcBytes(data, c, i, end);
  while (i < end) {
    c = t[(c ^ data[i++]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// Caminho rápido para [Uint8List]: lê 8 bytes por iteração com [ByteData]
/// (função separada para que o compilador AOT especialize os acessos).
int _crcBytes(Uint8List data, int c, int i, int end) {
  final t = _tables;
  final bd = ByteData.sublistView(data);
  final end8 = end - 8;
  while (i <= end8) {
    c ^= bd.getUint32(i, Endian.little);
    final hi = bd.getUint32(i + 4, Endian.little);
    c = t[0x700 + (c & 0xff)] ^
        t[0x600 + ((c >>> 8) & 0xff)] ^
        t[0x500 + ((c >>> 16) & 0xff)] ^
        t[0x400 + (c >>> 24)] ^
        t[0x300 + (hi & 0xff)] ^
        t[0x200 + ((hi >>> 8) & 0xff)] ^
        t[0x100 + ((hi >>> 16) & 0xff)] ^
        t[hi >>> 24];
    i += 8;
  }
  while (i < end) {
    c = t[(c ^ data[i++]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
