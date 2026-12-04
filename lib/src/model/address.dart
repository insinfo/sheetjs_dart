/// A1-style addresses and ranges, like SheetJS's `encode_cell`,
/// `decode_range`, etc. (`bits/25_cellutils.js` and `bits/27_csfutils.js`).
///
/// Rows and columns are zero-based: `A1` is `r: 0, c: 0`.
library;

/// Cell address (SheetJS's `{r, c}`).
class CellAddress {
  /// Row, zero-based.
  int r;

  /// Column, zero-based.
  int c;

  CellAddress(this.r, this.c);

  /// Decodes `"B3"` (or `"$B$3"`).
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

/// Rectangular range (SheetJS's `{s, e}`), with inclusive start and end.
class CellRange {
  /// Top-left corner.
  CellAddress s;

  /// Bottom-right corner.
  CellAddress e;

  CellRange(this.s, this.e);

  /// Range from zero-based coordinates.
  CellRange.fromBounds(int sr, int sc, int er, int ec)
      : s = CellAddress(sr, sc),
        e = CellAddress(er, ec);

  /// Decodes `"A1:C10"` (a single cell also works: `"B2"`).
  factory CellRange.parse(String ref) => decodeRange(ref);

  CellRange copy() => CellRange(s.copy(), e.copy());

  /// Number of rows.
  int get rowCount => e.r - s.r + 1;

  /// Number of columns.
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

/// `"AB" → 27`; ignores `$`.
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

/// `"1" → 0`; ignores `$`.
int decodeRow(String row) {
  final s = row.startsWith(r'$') ? row.substring(1) : row;
  return int.parse(s) - 1;
}

/// `CellAddress(2, 1) → "B3"`.
String encodeCell(CellAddress a) => encodeCol(a.c) + encodeRow(a.r);

/// Same as [encodeCell], without allocating the address.
String encodeCellRC(int r, int c) => encodeCol(c) + (r + 1).toString();

/// `"B3"` → `CellAddress(2, 1)`. Accepts `$` and lowercase. As in SheetJS,
/// the missing part (`"B"` without a row, `"3"` without a column) becomes -1.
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

/// `"A1:C3"` → range. `"A1"` becomes `A1:A1`.
CellRange decodeRange(String ref) {
  final idx = ref.indexOf(':');
  if (idx == -1) {
    final a = decodeCell(ref);
    return CellRange(a, a.copy());
  }
  return CellRange(decodeCell(ref.substring(0, idx)),
      decodeCell(ref.substring(idx + 1)));
}

/// Range → `"A1:C3"`; a single cell becomes `"A1"`.
String encodeRange(CellRange range) {
  final s = encodeCell(range.s);
  if (range.s.r == range.e.r && range.s.c == range.e.c) return s;
  return '$s:${encodeCell(range.e)}';
}

/// Like SheetJS's `safe_decode_range`: never throws, clamps to Excel's
/// limits (1,048,576 rows × 16,384 columns) and returns `A1:A1` on invalid
/// input.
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

/// Accepts a `String`, [CellRange] or [CellAddress] and returns a range.
CellRange toRange(Object ref) {
  if (ref is CellRange) return ref;
  if (ref is CellAddress) return CellRange(ref.copy(), ref.copy());
  if (ref is String) return decodeRange(ref);
  throw ArgumentError('intervalo inválido: $ref');
}

/// Accepts a `String` (`"B3"`) or a [CellAddress].
CellAddress toAddress(Object ref) {
  if (ref is CellAddress) return ref;
  if (ref is String) return decodeCell(ref);
  throw ArgumentError('endereço inválido: $ref');
}
