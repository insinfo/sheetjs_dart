/// XML escaping and unescaping, without RegExp on the hot paths.
library;

/// Decodes XML entities (`&lt;`, `&amp;`, `&#10;`, `&#x41;`...) in the range
/// [start, end) of [s]. Without `&`, returns the range itself without any
/// further copying.
String unescapeXml(String s, [int start = 0, int? end]) {
  final e = end ?? s.length;
  var amp = start;
  while (amp < e && s.codeUnitAt(amp) != 38) {
    amp++;
  }
  if (amp >= e) {
    return start == 0 && e == s.length ? s : s.substring(start, e);
  }
  final b = StringBuffer();
  var i = amp, last = start;
  while (i < e) {
    final ch = s.codeUnitAt(i);
    if (ch != 38) {
      i++;
      continue;
    }
    var semi = i + 1;
    final lim = i + 13 < e ? i + 13 : e;
    while (semi < lim && s.codeUnitAt(semi) != 59) {
      semi++;
    }
    if (semi >= lim) {
      i++;
      continue;
    }
    String? rep;
    final c1 = s.codeUnitAt(i + 1);
    if (c1 == 35) {
      // &#...;
      int? code;
      if (i + 2 < semi && (s.codeUnitAt(i + 2) | 0x20) == 0x78) {
        code = int.tryParse(s.substring(i + 3, semi), radix: 16);
      } else {
        code = int.tryParse(s.substring(i + 2, semi));
      }
      if (code != null && code >= 0 && code <= 0x10FFFF) rep = String.fromCharCode(code);
    } else {
      switch (s.substring(i + 1, semi)) {
        case 'lt':
          rep = '<';
        case 'gt':
          rep = '>';
        case 'amp':
          rep = '&';
        case 'quot':
          rep = '"';
        case 'apos':
          rep = "'";
      }
    }
    if (rep == null) {
      i++;
      continue;
    }
    if (i > last) b.write(s.substring(last, i));
    b.write(rep);
    i = semi + 1;
    last = i;
  }
  if (last < e) b.write(s.substring(last, e));
  return b.toString();
}

bool _needsTextEscape(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 38 || c == 60 || c == 62 || (c < 32 && c != 9 && c != 10 && c != 13)) {
      return true;
    }
  }
  return false;
}

/// Escapes element text: `&`, `<`, `>`; removes control characters that are
/// invalid in XML 1.0.
String escapeXmlText(String s) {
  if (!_needsTextEscape(s)) return s;
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    switch (c) {
      case 38:
        b.write('&amp;');
      case 60:
        b.write('&lt;');
      case 62:
        b.write('&gt;');
      default:
        if (c < 32 && c != 9 && c != 10 && c != 13) continue;
        b.writeCharCode(c);
    }
  }
  return b.toString();
}

/// Escapes an attribute value enclosed in double quotes. Line breaks and tabs
/// become numeric references, so they are not normalized when read back.
String escapeXmlAttr(String s) {
  var needs = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 38 || c == 60 || c == 62 || c == 34 || c < 32) {
      needs = true;
      break;
    }
  }
  if (!needs) return s;
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    switch (c) {
      case 38:
        b.write('&amp;');
      case 60:
        b.write('&lt;');
      case 62:
        b.write('&gt;');
      case 34:
        b.write('&quot;');
      case 9:
        b.write('&#9;');
      case 10:
        b.write('&#10;');
      case 13:
        b.write('&#13;');
      default:
        if (c < 32) continue;
        b.writeCharCode(c);
    }
  }
  return b.toString();
}

/// `true`, `1`, `on` → true (SheetJS's `parsexmlbool`).
bool parseXmlBool(String? value) {
  switch (value) {
    case '1':
    case 'true':
    case 'TRUE':
    case 'True':
    case 'on':
      return true;
  }
  return false;
}
