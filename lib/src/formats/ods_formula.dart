/// Formula conversion between OpenFormula (ODF) and Excel A1 style
/// (`ods_to_csf_formula`, `csf_to_ods_formula`, `ods_to_csf_3D` and
/// `csf_to_ods_3D` from `bits/65_fods.js`).
///
/// SheetJS converts with RegExp ("TODO: actually parse formulae"); here a
/// tokenizer respects quoted strings and converts references with `$`,
/// with sheet names, and ranges spanning sheets.
library;

/// `of:=SUM([.A1:.B2];[$Sheet2.C3])` → `SUM(A1:B2,Sheet2!C3)`.
String odsToCsfFormula(String f) {
  if (f.startsWith('of:')) f = f.substring(3);
  if (f.startsWith('=')) {
    f = f.substring(1);
    if (f.startsWith('=')) f = f.substring(1);
  }
  final out = StringBuffer();
  final n = f.length;
  var i = 0;
  while (i < n) {
    final ch = f.codeUnitAt(i);
    if (ch == 34) {
      // "text", with "" as an escaped quote
      final start = i++;
      while (i < n) {
        if (f.codeUnitAt(i) == 34) {
          if (i + 1 < n && f.codeUnitAt(i + 1) == 34) {
            i += 2;
            continue;
          }
          break;
        }
        i++;
      }
      i++;
      out.write(f.substring(start, i > n ? n : i));
      continue;
    }
    if (ch == 91) {
      // [reference]
      final end = _closingBracket(f, i);
      out.write(_odsRefToA1(f.substring(i + 1, end)));
      i = end + 1;
      continue;
    }
    switch (ch) {
      case 59: // ;
      case 126: // ~
        out.write(',');
      case 124: // |
        out.write(';');
      default:
        out.writeCharCode(ch);
    }
    i++;
  }
  return out.toString().replaceAll('COM.MICROSOFT.', '');
}

int _closingBracket(String f, int open) {
  var i = open + 1;
  var inQuote = false;
  while (i < f.length) {
    final c = f.codeUnitAt(i);
    if (c == 39) {
      if (inQuote && i + 1 < f.length && f.codeUnitAt(i + 1) == 39) {
        i += 2;
        continue;
      }
      inQuote = !inQuote;
    } else if (c == 93 && !inQuote) {
      return i;
    }
    i++;
  }
  return f.length - 1;
}

/// Splits [s] on [sep] outside single quotes.
List<String> _splitOutsideQuotes(String s, int sep) {
  final parts = <String>[];
  var inQuote = false, last = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 39) {
      inQuote = !inQuote;
    } else if (c == sep && !inQuote) {
      parts.add(s.substring(last, i));
      last = i + 1;
    }
  }
  parts.add(s.substring(last));
  return parts;
}

/// One end of the reference: `$Sheet1.$A$1` → (`Sheet1`, `$A$1`).
(String?, String) _splitSheet(String part) {
  final pieces = _splitOutsideQuotes(part, 46); // .
  if (pieces.length == 1) return (null, part);
  final cell = pieces.removeLast();
  var sheet = pieces.join('.');
  if (sheet.startsWith(r'$')) sheet = sheet.substring(1);
  return (sheet.isEmpty ? null : sheet, cell);
}

String _quoteSheet(String sheet) {
  if (sheet.startsWith("'")) return sheet;
  if (RegExp(r'^[A-Za-z_À-￿][\w.À-￿]*$').hasMatch(sheet)) return sheet;
  return "'${sheet.replaceAll("'", "''")}'";
}

String _odsRefToA1(String ref) {
  final ends = _splitOutsideQuotes(ref, 58); // :
  final b = StringBuffer();
  String? firstSheet;
  for (var k = 0; k < ends.length; k++) {
    final (sheet, cell) = _splitSheet(ends[k]);
    if (cell.startsWith('#')) return cell; // #REF!
    if (k > 0) b.write(':');
    if (sheet != null && (k == 0 || sheet != firstSheet)) {
      if (sheet.startsWith('#')) return sheet;
      b.write(_quoteSheet(sheet));
      b.write('!');
    }
    if (k == 0) firstSheet = sheet;
    b.write(cell);
  }
  return b.toString();
}

/// `SUM(A1:B2,Sheet2!C3)` → `of:=SUM([.A1:.B2];[$Sheet2.C3])`.
String csfToOdsFormula(String f) {
  if (f.startsWith('=')) f = f.substring(1);
  final out = StringBuffer('of:=');
  final n = f.length;
  var i = 0;
  var prevIdent = false;
  while (i < n) {
    final ch = f.codeUnitAt(i);
    if (ch == 34) {
      final start = i++;
      while (i < n) {
        if (f.codeUnitAt(i) == 34) {
          if (i + 1 < n && f.codeUnitAt(i + 1) == 34) {
            i += 2;
            continue;
          }
          break;
        }
        i++;
      }
      i++;
      out.write(f.substring(start, i > n ? n : i));
      prevIdent = false;
      continue;
    }
    if (!prevIdent) {
      final m = _a1Ref.matchAsPrefix(f, i);
      if (m != null) {
        final after = m.end < n ? f.codeUnitAt(m.end) : 0;
        // not a reference if followed by a letter, digit, _, . or (
        if (!_isIdentChar(after) && after != 40 && after != 46) {
          out.write(_a1RefToOds(m));
          i = m.end;
          prevIdent = false;
          continue;
        }
      }
    }
    switch (ch) {
      case 59: // ; (row separator in arrays)
        out.write('|');
      case 44: // ,
        out.write(';');
      default:
        out.writeCharCode(ch);
    }
    prevIdent = _isIdentChar(ch) || ch == 46;
    i++;
  }
  return out.toString();
}

bool _isIdentChar(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c > 127;

final RegExp _a1Ref = RegExp(
    r"(?:('(?:[^']|'')+'|[A-Za-z_À-￿][\w.À-￿]*)!)?(\$?[A-Za-z]{1,3}\$?\d{1,7})(?::(\$?[A-Za-z]{1,3}\$?\d{1,7}))?");

String _a1RefToOds(Match m) {
  final sheet = m.group(1);
  final s = sheet == null ? '.' : '\$$sheet.';
  final a = m.group(2)!.toUpperCase();
  final b = m.group(3)?.toUpperCase();
  return b == null ? '[$s$a]' : '[$s$a:.$b]';
}

/// `$Sheet1.$A$1:.$B$5` → (`Sheet1`, `$A$1:$B$5`), like `ods_to_csf_3D`.
(String, String) odsToCsf3D(String r) {
  final ends = _splitOutsideQuotes(r, 58);
  final (sheet, a) = _splitSheet(ends[0]);
  var range = a;
  if (ends.length > 1) {
    final (_, b) = _splitSheet(ends[1]);
    range = '$a:$b';
  }
  var s = sheet ?? '';
  if (s.startsWith("'") && s.endsWith("'") && s.length >= 2) {
    s = s.substring(1, s.length - 1).replaceAll("''", "'");
  }
  return (s, range);
}

/// `Sheet1!$A$1:$B$5` → `Sheet1.$A$1:.$B$5` (`csf_to_ods_3D`).
String csfToOds3D(String r) {
  final bang = r.lastIndexOf('!');
  if (bang < 0) return r.replaceFirst(':', ':.');
  final sheet = r.substring(0, bang);
  final range = r.substring(bang + 1);
  return '$sheet.${range.replaceFirst(':', ':.')}';
}
