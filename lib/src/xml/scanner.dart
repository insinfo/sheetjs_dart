/// Scanning XML tag reader that builds no tree and uses no RegExp.
///
/// Plays the role of SheetJS's `xlmlregex`/`parsexmltag`, but in a single
/// pass over the text: each call to [XmlScanner.next] advances to the next tag
/// and exposes positions; the name and attributes only become `String`s on
/// request.
library;

import 'escape.dart';

/// Text in [start, end) of [s] without markup: decodes entities, discards
/// comments/PIs and keeps CDATA content verbatim.
String xmlText(String s, int start, int end) {
  final lt = s.indexOf('<', start);
  if (lt < 0 || lt >= end) return unescapeXml(s, start, end);
  final b = StringBuffer();
  var i = start;
  while (i < end) {
    final p = s.indexOf('<', i);
    if (p < 0 || p >= end) {
      b.write(unescapeXml(s, i, end));
      break;
    }
    if (p > i) b.write(unescapeXml(s, i, p));
    if (s.startsWith('<![CDATA[', p)) {
      final q = s.indexOf(']]>', p + 9);
      final qe = q < 0 || q > end ? end : q;
      b.write(s.substring(p + 9, qe));
      i = qe + 3;
    } else if (s.startsWith('<!--', p)) {
      final q = s.indexOf('-->', p + 4);
      i = q < 0 ? end : q + 3;
    } else {
      final q = s.indexOf('>', p + 1);
      i = q < 0 ? end : q + 1;
    }
  }
  return b.toString();
}

/// Type of the current token.
enum XmlTokenKind {
  /// `<a ...>`
  start,

  /// `</a>`
  end,

  /// `<a .../>`
  empty,

  /// Comment, processing instruction, CDATA or DOCTYPE (only with
  /// `reportSpecial`).
  special,
}

class XmlScanner {
  /// Full XML text.
  final String src;

  /// Also returns comments, PIs, CDATA and DOCTYPE as [XmlTokenKind.special].
  final bool reportSpecial;

  int _pos;

  /// Type of the current token.
  XmlTokenKind kind = XmlTokenKind.start;

  /// Position of the `<` of the current tag.
  int tagStart = 0;

  /// Position right after the `>` of the current tag.
  int tagEnd = 0;

  /// End of the previous tag: the text between tags is `[prevEnd, tagStart)`.
  int prevEnd = 0;

  /// Start and end of the qualified name (`table:table-cell`).
  int nameStart = 0, nameEnd = 0;

  /// Start of the local name (after the `:`).
  int localStart = 0;

  /// End of the attributes (before `/>` or `>`).
  int _attrEnd = 0;

  XmlScanner(this.src, {this.reportSpecial = false, int start = 0}) : _pos = start;

  /// Current read position.
  int get position => _pos;
  set position(int p) => _pos = p;

  bool get isStart => kind == XmlTokenKind.start;
  bool get isEnd => kind == XmlTokenKind.end;
  bool get isEmpty => kind == XmlTokenKind.empty;

  /// Opens an element (with or without content).
  bool get opens => kind == XmlTokenKind.start || kind == XmlTokenKind.empty;

  /// Advances to the next tag. Returns `false` at the end of the text.
  bool next() {
    final s = src;
    final n = s.length;
    prevEnd = tagEnd;
    var i = _pos;
    while (true) {
      final lt = s.indexOf('<', i);
      if (lt < 0 || lt + 1 >= n) {
        _pos = n;
        tagStart = tagEnd = n;
        return false;
      }
      final c1 = s.codeUnitAt(lt + 1);
      if (c1 == 33 /* ! */ || c1 == 63 /* ? */) {
        final end = _specialEnd(lt);
        if (reportSpecial) {
          kind = XmlTokenKind.special;
          tagStart = lt;
          tagEnd = end;
          nameStart = nameEnd = localStart = lt;
          _pos = end;
          return true;
        }
        i = end;
        continue;
      }
      tagStart = lt;
      var j = lt + 1;
      if (c1 == 47 /* / */) {
        kind = XmlTokenKind.end;
        j++;
      } else {
        kind = XmlTokenKind.start;
      }
      nameStart = j;
      localStart = j;
      // name
      while (j < n) {
        final c = s.codeUnitAt(j);
        if (c == 32 || c == 62 || c == 47 || c == 9 || c == 10 || c == 13) break;
        if (c == 58) localStart = j + 1;
        j++;
      }
      nameEnd = j;
      // end of the tag, honoring quotes
      while (j < n) {
        final c = s.codeUnitAt(j);
        if (c == 62) break;
        if (c == 34 || c == 39) {
          final q = s.indexOf(String.fromCharCode(c), j + 1);
          j = q < 0 ? n : q + 1;
          continue;
        }
        j++;
      }
      if (j >= n) throw FormatException('Unterminated XML tag', s, lt);
      if (kind == XmlTokenKind.start && s.codeUnitAt(j - 1) == 47) {
        kind = XmlTokenKind.empty;
        _attrEnd = j - 1;
      } else {
        _attrEnd = j;
      }
      tagEnd = j + 1;
      _pos = tagEnd;
      return true;
    }
  }

  int _specialEnd(int lt) {
    final s = src;
    if (s.startsWith('<!--', lt)) {
      final e = s.indexOf('-->', lt + 4);
      return e < 0 ? s.length : e + 3;
    }
    if (s.startsWith('<![CDATA[', lt)) {
      final e = s.indexOf(']]>', lt + 9);
      return e < 0 ? s.length : e + 3;
    }
    if (s.codeUnitAt(lt + 1) == 63) {
      final e = s.indexOf('?>', lt + 2);
      return e < 0 ? s.length : e + 2;
    }
    // <!DOCTYPE ... [ ... ]>
    var depth = 0;
    for (var j = lt + 2; j < s.length; j++) {
      final c = s.codeUnitAt(j);
      if (c == 91) depth++;
      if (c == 93) depth--;
      if (c == 62 && depth <= 0) return j + 1;
    }
    return s.length;
  }

  /// Qualified name of the current tag.
  String get name => src.substring(nameStart, nameEnd);

  /// Local name (without prefix).
  String get localName => src.substring(localStart, nameEnd);

  /// Whether the qualified name is [qname]. Does not allocate.
  bool nameIs(String qname) =>
      nameEnd - nameStart == qname.length && src.startsWith(qname, nameStart);

  /// Whether the local name is [local]. Does not allocate.
  bool localIs(String local) =>
      nameEnd - localStart == local.length && src.startsWith(local, localStart);

  /// Raw text of the current tag, from `<` to `>`.
  String get raw => src.substring(tagStart, tagEnd);

  /// Value (already decoded) of the attribute with qualified name [qname].
  String? attr(String qname) {
    final start = attrStart(qname);
    return start < 0 ? null : unescapeXml(src, start, _valueEnd);
  }

  int _valueEnd = 0;

  /// End of the value found by the last successful [attrStart].
  int get attrValueEnd => _valueEnd;

  /// Position in [src] where the raw (not decoded) value of the attribute
  /// [qname] starts, or -1 when the tag does not have it; the value ends at
  /// [attrValueEnd]. Lets hot loops read short values (cell references,
  /// numbers) without allocating.
  int attrStart(String qname) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    final qn = qname.length;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return -1;
      final quote = c;
      var q = i + 1;
      final n = s.length;
      while (q < n && s.codeUnitAt(q) != quote) {
        q++;
      }
      if (q >= n) return -1;
      if (ne - ns == qn && s.startsWith(qname, ns)) {
        _valueEnd = q;
        return i + 1;
      }
      i = q + 1;
    }
    return -1;
  }

  /// Value of the first attribute whose local name is [local], with any prefix.
  String? attrLocal(String local) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    final ln = local.length;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      var ls = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        if (c == 58) ls = i + 1;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return null;
      final quote = c;
      var q = i + 1;
      while (q < s.length && s.codeUnitAt(q) != quote) {
        q++;
      }
      if (q >= s.length) return null;
      if (ne - ls == ln && s.startsWith(local, ls) && !(ls == ns + 6 && s.startsWith('xmlns:', ns))) {
        return unescapeXml(s, i + 1, q);
      }
      i = q + 1;
    }
    return null;
  }

  /// All attributes, in order, with qualified names and decoded
  /// values.
  void forEachAttr(void Function(String name, String value) f) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return;
      final q = s.indexOf(String.fromCharCode(c), i + 1);
      if (q < 0) return;
      f(s.substring(ns, ne), unescapeXml(s, i + 1, q));
      i = q + 1;
    }
  }

  /// Attributes as a map. With [local], the keys have no prefix (like
  /// SheetJS's `parsexmltag`); the first occurrence of each name wins.
  Map<String, String> attrs({bool local = false}) {
    final m = <String, String>{};
    forEachAttr((k, v) {
      if (local) {
        if (k.startsWith('xmlns')) return;
        final i = k.indexOf(':');
        if (i >= 0) k = k.substring(i + 1);
      }
      m.putIfAbsent(k, () => v);
    });
    return m;
  }

  /// Decoded text from [from] to the start of the current tag. Comments and PIs
  /// in between are discarded; CDATA content is kept verbatim.
  String textSince(int from) => xmlText(src, from, tagStart);

  /// Skips the content of the current element up to the matching closing tag.
  /// Returns the position of the `<` of the closing tag.
  int skipElement() {
    if (kind != XmlTokenKind.start) return tagStart;
    var depth = 1;
    while (next()) {
      if (kind == XmlTokenKind.start) {
        depth++;
      } else if (kind == XmlTokenKind.end) {
        if (--depth == 0) return tagStart;
      }
    }
    return src.length;
  }
}
