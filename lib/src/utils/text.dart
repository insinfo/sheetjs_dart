/// Dependency-free text decoding and encoding.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Decodes text bytes, detecting UTF-8, UTF-16 LE and UTF-16 BE BOMs.
/// Without a BOM, tries UTF-8 and falls back to Latin-1 (approximately
/// Windows-1252) if the bytes are not valid UTF-8.
String utf8DecodeBom(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    return utf8.decode(Uint8List.sublistView(b, 3), allowMalformed: true);
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) return _utf16(b, 2, true);
  if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) return _utf16(b, 2, false);
  try {
    return utf8.decode(b);
  } on FormatException {
    return _cp1252(b);
  }
}

String _utf16(Uint8List b, int start, bool le) {
  final n = (b.length - start) >> 1;
  final units = Uint16List(n);
  for (var i = 0, j = start; i < n; i++, j += 2) {
    units[i] = le ? b[j] | (b[j + 1] << 8) : (b[j] << 8) | b[j + 1];
  }
  return String.fromCharCodes(units);
}

const List<int> _cp1252High = [
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
];

/// Windows-1252 (Excel's "ANSI" code page in Portuguese locales).
String _cp1252(Uint8List b) {
  final units = Uint16List(b.length);
  for (var i = 0; i < b.length; i++) {
    final c = b[i];
    units[i] = c >= 0x80 && c < 0xA0 ? _cp1252High[c - 0x80] : c;
  }
  return String.fromCharCodes(units);
}

/// UTF-16 LE text with BOM (the Excel/SheetJS `txt` format).
Uint8List encodeUtf16le(String s, {bool bom = true}) {
  final off = bom ? 2 : 0;
  final out = Uint8List(off + s.length * 2);
  if (bom) {
    out[0] = 0xFF;
    out[1] = 0xFE;
  }
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    out[off + 2 * i] = c & 0xFF;
    out[off + 2 * i + 1] = c >> 8;
  }
  return out;
}

/// UTF-8, optionally with BOM.
Uint8List encodeUtf8(String s, {bool bom = false}) {
  final body = utf8.encode(s);
  if (!bom) return body;
  final out = Uint8List(body.length + 3);
  out[0] = 0xEF;
  out[1] = 0xBB;
  out[2] = 0xBF;
  out.setRange(3, out.length, body);
  return out;
}
