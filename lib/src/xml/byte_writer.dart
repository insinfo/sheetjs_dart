/// Growable UTF-8 byte buffer for writing large XML parts (the `sheetData` of
/// a worksheet) without building a `String` first and encoding it afterwards.
library;

import 'dart:typed_data';

/// Appends markup, numbers and escaped text as UTF-8 bytes.
class XmlByteWriter {
  Uint8List _buf;
  int _len = 0;

  XmlByteWriter([int capacity = 1 << 16]) : _buf = Uint8List(capacity);

  /// Number of bytes written.
  int get length => _len;

  /// The bytes written so far (a view, not a copy).
  Uint8List get bytes => Uint8List.sublistView(_buf, 0, _len);

  void _grow(int need) {
    var cap = _buf.length * 2;
    while (cap < _len + need) {
      cap *= 2;
    }
    final next = Uint8List(cap);
    next.setRange(0, _len, _buf);
    _buf = next;
  }

  /// Appends [s] without escaping. ASCII is copied directly; anything else is
  /// encoded as UTF-8 (a lone surrogate becomes U+FFFD, as in `utf8.encode`).
  void raw(String s) {
    final n = s.length;
    if (_len + n > _buf.length) _grow(n);
    final buf = _buf;
    var p = _len;
    for (var i = 0; i < n; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x80) {
        _len = p;
        _rawUtf8(s, i);
        return;
      }
      buf[p++] = c;
    }
    _len = p;
  }

  void _rawUtf8(String s, int from) {
    final n = s.length;
    for (var i = from; i < n; i++) {
      i = _char(s, i, s.codeUnitAt(i));
    }
  }

  /// Writes the character at [i] (code unit [c]) as UTF-8 and returns the
  /// index of its last code unit.
  int _char(String s, int i, int c) {
    if (_len + 4 > _buf.length) _grow(4);
    final buf = _buf;
    if (c < 0x80) {
      buf[_len++] = c;
    } else if (c < 0x800) {
      buf[_len++] = 0xC0 | (c >> 6);
      buf[_len++] = 0x80 | (c & 0x3F);
    } else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      final d = s.codeUnitAt(i + 1);
      if (d >= 0xDC00 && d <= 0xDFFF) {
        final cp = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
        buf[_len++] = 0xF0 | (cp >> 18);
        buf[_len++] = 0x80 | ((cp >> 12) & 0x3F);
        buf[_len++] = 0x80 | ((cp >> 6) & 0x3F);
        buf[_len++] = 0x80 | (cp & 0x3F);
        return i + 1;
      }
      _replacement(buf);
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      _replacement(buf);
    } else {
      buf[_len++] = 0xE0 | (c >> 12);
      buf[_len++] = 0x80 | ((c >> 6) & 0x3F);
      buf[_len++] = 0x80 | (c & 0x3F);
    }
    return i;
  }

  void _replacement(Uint8List buf) {
    buf[_len++] = 0xEF;
    buf[_len++] = 0xBF;
    buf[_len++] = 0xBD;
  }

  /// Appends [v] in decimal.
  void integer(int v) {
    if (v < 0) {
      raw('$v');
      return;
    }
    if (_len + 20 > _buf.length) _grow(20);
    final buf = _buf;
    if (v < 10) {
      buf[_len++] = 48 + v;
      return;
    }
    var digits = 0;
    for (var t = v; t > 0; t ~/= 10) {
      digits++;
    }
    var p = _len + digits;
    _len = p;
    for (var t = v; t > 0; t ~/= 10) {
      buf[--p] = 48 + t % 10;
    }
  }

  /// Appends [s] as OOXML element text: `&`, `<` and `>` become entities,
  /// control characters become `_xHHHH_`, and every `_` that starts a
  /// literal `_xHHHH_` is written `_x005F_`, so that Excel reads back the
  /// same text. Overlapping sequences (`_x0041_x0042_`) are all protected:
  /// a reader resumes right after each escape and would decode the second.
  void ooxmlText(String s) {
    final n = s.length;
    if (_len + n > _buf.length) _grow(n);
    final buf = _buf;
    var p = _len;
    var i = 0;
    // fast path: ASCII without anything to escape
    for (; i < n; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x80 || c < 32 || c == 38 || c == 60 || c == 62 || c == 95) break;
      buf[p++] = c;
    }
    _len = p;
    if (i == n) return;
    for (; i < n; i++) {
      final c = s.codeUnitAt(i);
      switch (c) {
        case 38:
          raw('&amp;');
        case 60:
          raw('&lt;');
        case 62:
          raw('&gt;');
        case 95:
          if (_isHexEscape(s, i)) {
            raw('_x005F_');
          } else {
            raw('_');
          }
        default:
          if (c < 32 && c != 9 && c != 10 && c != 13) {
            raw('_x');
            raw(c.toRadixString(16).toUpperCase().padLeft(4, '0'));
            raw('_');
          } else {
            i = _char(s, i, c);
          }
      }
    }
  }

  /// `_xHHHH_` starts at [i].
  static bool _isHexEscape(String s, int i) {
    if (i + 6 >= s.length || s.codeUnitAt(i + 1) != 120 || s.codeUnitAt(i + 6) != 95) return false;
    for (var k = i + 2; k < i + 6; k++) {
      final h = s.codeUnitAt(k);
      if (!((h >= 48 && h <= 57) || (h >= 65 && h <= 70) || (h >= 97 && h <= 102))) return false;
    }
    return true;
  }
}
