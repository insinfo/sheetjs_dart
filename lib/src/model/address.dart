/// Endereços e intervalos no estilo A1, como `encode_cell`, `decode_range` etc.
/// do SheetJS (`bits/25_cellutils.js` e `bits/27_csfutils.js`).
///
/// Linhas e colunas são base zero: `A1` é `r: 0, c: 0`.
library;

/// Endereço de uma célula (`{r, c}` do SheetJS).
class CellAddress {
  /// Linha, base zero.
  int r;

  /// Coluna, base zero.
  int c;

  CellAddress(this.r, this.c);

  /// Decodifica `"B3"` (ou `"$B$3"`).
  factory CellAddress.parse(String a1) => decodeCell(a1);

  CellAddress copy() => CellAddress(r, c);

  @override
  bool operator ==(Object other) =>
      other is CellAddress && other.r == r && other.c == c;

  @override
  int get hashCode => r * 16384 + c;

  @override
  String toString() => encodeCell(this);
}

/// Intervalo retangular (`{s, e}` do SheetJS), com início e fim inclusivos.
class CellRange {
  /// Canto superior esquerdo.
  CellAddress s;

  /// Canto inferior direito.
  CellAddress e;

  CellRange(this.s, this.e);

  /// Intervalo a partir das coordenadas base zero.
  CellRange.fromBounds(int sr, int sc, int er, int ec)
      : s = CellAddress(sr, sc),
        e = CellAddress(er, ec);

  /// Decodifica `"A1:C10"` (uma célula só também vale: `"B2"`).
  factory CellRange.parse(String ref) => decodeRange(ref);

  CellRange copy() => CellRange(s.copy(), e.copy());

  /// Número de linhas.
  int get rowCount => e.r - s.r + 1;

  /// Número de colunas.
  int get colCount => e.c - s.c + 1;

  bool contains(int r, int c) => r >= s.r && r <= e.r && c >= s.c && c <= e.c;

  @override
  bool operator ==(Object other) =>
      other is CellRange && other.s == s && other.e == e;

  @override
  int get hashCode => Object.hash(s, e);

  @override
  String toString() => encodeRange(this);
}

final List<String> _colCache = List<String>.generate(1024, _encodeColSlow);

String _encodeColSlow(int col) {
  if (col < 0) throw RangeError('coluna inválida: $col');
  final codes = <int>[];
  for (var c = col + 1; c > 0; c = (c - 1) ~/ 26) {
    codes.add(65 + (c - 1) % 26);
  }
  return String.fromCharCodes(codes.reversed);
}

/// `0 → "A"`, `27 → "AB"`.
String encodeCol(int col) =>
    col >= 0 && col < 1024 ? _colCache[col] : _encodeColSlow(col);

/// `"AB" → 27`; ignora `$`.
int decodeCol(String col) {
  var d = 0;
  for (var i = 0; i < col.length; i++) {
    final ch = col.codeUnitAt(i);
    if (ch == 36) continue; // $
    final u = ch >= 97 ? ch - 32 : ch;
    if (u < 65 || u > 90) break;
    d = 26 * d + u - 64;
  }
  return d - 1;
}

/// `0 → "1"`.
String encodeRow(int row) => '${row + 1}';

/// `"1" → 0`; ignora `$`.
int decodeRow(String row) {
  final s = row.startsWith(r'$') ? row.substring(1) : row;
  return int.parse(s) - 1;
}

/// `CellAddress(2, 1) → "B3"`.
String encodeCell(CellAddress a) => encodeCol(a.c) + encodeRow(a.r);

/// Igual a [encodeCell], sem alocar o endereço.
String encodeCellRC(int r, int c) => encodeCol(c) + (r + 1).toString();

/// `"B3"` → `CellAddress(2, 1)`. Aceita `$` e minúsculas. Como no SheetJS, a
/// parte ausente (`"B"` sem linha, `"3"` sem coluna) vira -1.
CellAddress decodeCell(String a1) {
  var c = 0, r = 0, i = 0;
  final n = a1.length;
  var hasCol = false, hasRow = false;
  for (; i < n; i++) {
    final ch = a1.codeUnitAt(i);
    if (ch == 36) continue;
    final u = ch >= 97 && ch <= 122 ? ch - 32 : ch;
    if (u >= 65 && u <= 90) {
      c = 26 * c + u - 64;
      hasCol = true;
    } else {
      break;
    }
  }
  for (; i < n; i++) {
    final ch = a1.codeUnitAt(i);
    if (ch == 36) continue;
    if (ch >= 48 && ch <= 57) {
      r = 10 * r + ch - 48;
      hasRow = true;
    } else {
      break;
    }
  }
  return CellAddress(hasRow ? r - 1 : -1, hasCol ? c - 1 : -1);
}

/// `"A1:C3"` → intervalo. `"A1"` vira `A1:A1`.
CellRange decodeRange(String ref) {
  final idx = ref.indexOf(':');
  if (idx == -1) {
    final a = decodeCell(ref);
    return CellRange(a, a.copy());
  }
  return CellRange(decodeCell(ref.substring(0, idx)),
      decodeCell(ref.substring(idx + 1)));
}

/// Intervalo → `"A1:C3"`; uma célula só vira `"A1"`.
String encodeRange(CellRange range) {
  final s = encodeCell(range.s);
  if (range.s.r == range.e.r && range.s.c == range.e.c) return s;
  return '$s:${encodeCell(range.e)}';
}

/// Como `safe_decode_range` do SheetJS: nunca lança, limita aos máximos do
/// Excel (1.048.576 linhas × 16.384 colunas) e devolve `A1:A1` em entrada
/// inválida.
CellRange safeDecodeRange(String range) {
  final o = CellRange.fromBounds(0, 0, 0, 0);
  var idx = 0, i = 0, cc = 0;
  final len = range.length;
  for (idx = 0; i < len; ++i) {
    cc = range.codeUnitAt(i) - 64;
    if (cc < 1 || cc > 26) break;
    idx = 26 * idx + cc;
  }
  o.s.c = --idx;
  for (idx = 0; i < len; ++i) {
    cc = range.codeUnitAt(i) - 48;
    if (cc < 0 || cc > 9) break;
    idx = 10 * idx + cc;
  }
  o.s.r = --idx;
  if (i == len || cc != 10) {
    o.e.c = o.s.c;
    o.e.r = o.s.r;
    return o;
  }
  ++i;
  for (idx = 0; i != len; ++i) {
    cc = range.codeUnitAt(i) - 64;
    if (cc < 1 || cc > 26) break;
    idx = 26 * idx + cc;
  }
  o.e.c = --idx;
  for (idx = 0; i != len; ++i) {
    cc = range.codeUnitAt(i) - 48;
    if (cc < 0 || cc > 9) break;
    idx = 10 * idx + cc;
  }
  o.e.r = --idx;
  return o;
}

/// Aceita `String`, [CellRange] ou [CellAddress] e devolve um intervalo.
CellRange toRange(Object ref) {
  if (ref is CellRange) return ref;
  if (ref is CellAddress) return CellRange(ref.copy(), ref.copy());
  if (ref is String) return decodeRange(ref);
  throw ArgumentError('intervalo inválido: $ref');
}

/// Aceita `String` (`"B3"`) ou [CellAddress].
CellAddress toAddress(Object ref) {
  if (ref is CellAddress) return ref;
  if (ref is String) return decodeCell(ref);
  throw ArgumentError('endereço inválido: $ref');
}
