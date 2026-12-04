/// Shifting of A1 references in XLSX shared formulas
/// (SheetJS `shift_formula_xlsx`): the formula of the master cell is copied
/// to the other cells of the group, moving the relative references.
library;

import '../model/address.dart';

final RegExp _ref = RegExp(
    r"(?:('(?:[^']|'')+'|[A-Za-z_À-￿][\w.À-￿]*)!)?(\$?)([A-Za-z]{1,3})(\$?)(\d{1,7})");

bool _identChar(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c == 46 || c > 127;

/// Shifts the relative references of [f] by [dr] rows and [dc] columns.
String shiftFormula(String f, int dr, int dc) {
  if (dr == 0 && dc == 0) return f;
  final out = StringBuffer();
  final n = f.length;
  var i = 0;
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
      continue;
    }
    final prev = i > 0 ? f.codeUnitAt(i - 1) : 0;
    if (!_identChar(prev)) {
      final m = _ref.matchAsPrefix(f, i);
      if (m != null) {
        final after = m.end < n ? f.codeUnitAt(m.end) : 0;
        if (!_identChar(after) && after != 40) {
          if (m.group(1) != null) {
            out.write(m.group(1));
            out.write('!');
          }
          final absC = m.group(2)!.isNotEmpty;
          final absR = m.group(4)!.isNotEmpty;
          var c = decodeCol(m.group(3)!);
          var r = int.parse(m.group(5)!) - 1;
          if (!absC) c += dc;
          if (!absR) r += dr;
          if (c < 0 || r < 0) {
            out.write('#REF!');
          } else {
            out
              ..write(absC ? r'$' : '')
              ..write(encodeCol(c))
              ..write(absR ? r'$' : '')
              ..write(r + 1);
          }
          i = m.end;
          continue;
        }
      }
    }
    out.writeCharCode(ch);
    i++;
  }
  return out.toString();
}

/// Adjusts the references of [f] after inserting ([delta] > 0) or deleting
/// ([delta] < 0) `|delta|` rows (or columns, when [rows] is false) at index
/// [at], as Excel does: absolute and relative references at or after [at]
/// move; references to deleted cells become `#REF!`, and ranges that lose
/// only part of their cells shrink.
///
/// Only references without a sheet prefix, or with the prefix [sheet], are
/// changed.
String adjustFormulaRefs(String f, {required bool rows, required int at, required int delta, String? sheet}) {
  if (delta == 0) return f;
  final out = StringBuffer();
  final n = f.length;
  final delEnd = at - delta; // exclusive end of the deleted band
  var i = 0;
  int? moveOne(int x) {
    if (x < at) return x;
    if (delta > 0) return x + delta;
    if (x < delEnd) return null;
    return x + delta;
  }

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
      continue;
    }
    final prev = i > 0 ? f.codeUnitAt(i - 1) : 0;
    if (!_identChar(prev)) {
      final m = _ref.matchAsPrefix(f, i);
      if (m != null) {
        final after = m.end < n ? f.codeUnitAt(m.end) : 0;
        if (!_identChar(after) && after != 40) {
          // second end of a range
          Match? m2;
          if (after == 58 && m.end + 1 < n) {
            final cand = _ref.matchAsPrefix(f, m.end + 1);
            if (cand != null && cand.group(1) == null) {
              final a2 = cand.end < n ? f.codeUnitAt(cand.end) : 0;
              if (!_identChar(a2) && a2 != 40) m2 = cand;
            }
          }
          final prefix = m.group(1);
          var target = prefix == null;
          if (!target && sheet != null) {
            var p = prefix;
            if (p.startsWith("'")) p = p.substring(1, p.length - 1).replaceAll("''", "'");
            target = p == sheet;
          }
          if (!target) {
            final end = m2?.end ?? m.end;
            out.write(f.substring(i, end));
            i = end;
            continue;
          }
          if (prefix != null) out.write('$prefix!');
          String enc(Match x, int r, int c) =>
              '${x.group(2)}${encodeCol(c)}${x.group(4)}${r + 1}';
          final c1 = decodeCol(m.group(3)!), r1 = int.parse(m.group(5)!) - 1;
          if (m2 == null) {
            final v = moveOne(rows ? r1 : c1);
            if (v == null) {
              out.write('#REF!');
            } else {
              out.write(rows ? enc(m, v, c1) : enc(m, r1, v));
            }
            i = m.end;
            continue;
          }
          final c2 = decodeCol(m2.group(3)!), r2 = int.parse(m2.group(5)!) - 1;
          var s = rows ? r1 : c1, e = rows ? r2 : c2;
          if (delta > 0) {
            if (s >= at) s += delta;
            if (e >= at) e += delta;
          } else {
            s = s < at ? s : (s >= delEnd ? s + delta : at);
            e = e < at ? e : (e >= delEnd ? e + delta : at - 1);
          }
          if (e < s) {
            out.write('#REF!');
          } else if (rows) {
            out.write('${enc(m, s, c1)}:${enc(m2, e, c2)}');
          } else {
            out.write('${enc(m, r1, s)}:${enc(m2, r2, e)}');
          }
          i = m2.end;
          continue;
        }
      }
    }
    out.writeCharCode(ch);
    i++;
  }
  return out.toString();
}
