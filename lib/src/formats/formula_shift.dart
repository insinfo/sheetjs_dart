/// Deslocamento de referências A1 em fórmulas compartilhadas do XLSX
/// (`shift_formula_xlsx` do SheetJS): a fórmula da célula mestre é copiada
/// para as demais células do grupo, movendo as referências relativas.
library;

import '../model/address.dart';

final RegExp _ref = RegExp(
    r"(?:('(?:[^']|'')+'|[A-Za-z_À-￿][\w.À-￿]*)!)?(\$?)([A-Za-z]{1,3})(\$?)(\d{1,7})");

bool _identChar(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c == 46 || c > 127;

/// Desloca as referências relativas de [f] em [dr] linhas e [dc] colunas.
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
