/// Cell, like SheetJS's `Cell` object (`{t, v, w, f, F, z, l, c, ...}`).
library;

import 'style.dart';

/// Cell type (SheetJS's `cell.t`). The names mirror the SheetJS letters.
enum CellType {
  /// Boolean (`'b'`).
  b,

  /// Number (`'n'`). Dates are also numbers when `cellDates` is false.
  n,

  /// Text (`'s'`).
  s,

  /// Date (`'d'`), with `v` of type `DateTime` ("wall-clock" UTC).
  d,

  /// Error (`'e'`): `v` is the numeric code (see [errorCodes]) and `w` the text.
  e,

  /// Empty cell kept only for its style or comment (`'z'`, "stub").
  z;

  /// The SheetJS letter.
  String get code => name;

  static CellType? fromCode(String code) => switch (code) {
        'b' => b,
        'n' => n,
        's' || 'str' => s,
        'd' => d,
        'e' => e,
        'z' => z,
        _ => null,
      };
}

/// Excel error codes (SheetJS's `BErr`).
const Map<int, String> errorCodes = {
  0x00: '#NULL!',
  0x07: '#DIV/0!',
  0x0F: '#VALUE!',
  0x17: '#REF!',
  0x1D: '#NAME?',
  0x24: '#NUM!',
  0x2A: '#N/A',
  0x2B: '#GETTING_DATA',
  0xFF: '#WTF?',
};

/// Inverse of [errorCodes] (SheetJS's `RBErr`).
const Map<String, int> errorValues = {
  '#NULL!': 0x00,
  '#DIV/0!': 0x07,
  '#VALUE!': 0x0F,
  '#REF!': 0x17,
  '#NAME?': 0x1D,
  '#NUM!': 0x24,
  '#N/A': 0x2A,
  '#GETTING_DATA': 0x2B,
  '#WTF?': 0xFF,
};

/// Cell hyperlink (`cell.l`).
class Hyperlink {
  /// Target: URL, path or internal reference `#Sheet1!A1`.
  String target;

  /// Tooltip shown on mouse hover.
  String? tooltip;

  Hyperlink(this.target, {this.tooltip});

  @override
  String toString() => 'Hyperlink($target)';
}

/// Cell comment (one item of `cell.c`).
class CellComment {
  /// Author.
  String? a;

  /// Text.
  String t;

  /// Threaded comment (Excel 365).
  bool threaded;

  CellComment(this.t, {this.a, this.threaded = false});

  @override
  String toString() => 'CellComment(${a ?? ''}: $t)';
}

/// A cell. The fields mirror the SheetJS names:
///
/// | field | SheetJS | content |
/// | --- | --- | --- |
/// | [t] | `t` | type |
/// | [v] | `v` | raw value: `num`, `String`, `bool`, `DateTime` or error code |
/// | [w] | `w` | formatted text |
/// | [f] | `f` | A1-style formula, without the `=` |
/// | [F] | `F` | array formula range, on the origin cell |
/// | [z] | `z` | number format |
/// | [l] | `l` | hyperlink |
/// | [c] | `c` | comments |
/// | [h] | `h` | rich text as HTML |
/// | [s] | `s` | style, free-form (format-dependent) |
class Cell {
  CellType t;
  Object? v;
  String? w;
  String? f;
  // ignore: non_constant_identifier_names
  String? F;
  String? z;
  Hyperlink? l;
  List<CellComment>? c;

  /// Hidden comments (SheetJS's `cell.c.hidden`).
  bool commentsHidden = false;
  String? h;

  /// Style. In XLSX it is a [CellStyle] (see [style]); other formats may
  /// store other objects.
  Object? s;

  /// [s] as a [CellStyle], or `null`.
  CellStyle? get style {
    final x = s;
    return x is CellStyle ? x : null;
  }

  set style(CellStyle? value) => s = value;

  Cell(this.t, [this.v, this.w]) ;

  /// Text cell.
  Cell.string(String value, {CellStyle? style}) : this._styled(CellType.s, value, style);

  /// Numeric cell, optionally with a format.
  Cell.number(num value, {this.z, CellStyle? style})
      : t = CellType.n,
        v = value,
        s = style;

  /// Boolean cell.
  Cell.boolean(bool value, {CellStyle? style}) : this._styled(CellType.b, value, style);

  /// Date cell (`t: 'd'`).
  Cell.date(DateTime value, {this.z, CellStyle? style})
      : t = CellType.d,
        v = value,
        s = style;

  /// Empty cell that only carries a style.
  Cell.blank({CellStyle? style}) : this._styled(CellType.z, null, style);

  Cell._styled(this.t, this.v, this.s);

  /// Error cell from the text (`#N/A`) or the code.
  factory Cell.error(Object err) {
    if (err is int) return Cell(CellType.e, err, errorCodes[err]);
    final s = err.toString();
    return Cell(CellType.e, errorValues[s] ?? 0x0F, s);
  }

  /// Formula cell; [v] is the last computed value, if any.
  factory Cell.formula(String formula, [Object? v]) {
    final f = formula.startsWith('=') ? formula.substring(1) : formula;
    final cell = Cell.fromValue(v)..f = f;
    if (v == null) cell.t = CellType.n;
    return cell;
  }

  /// Infers the type from the value, like SheetJS's `sheet_add_aoa`.
  factory Cell.fromValue(Object? value) {
    if (value is Cell) return value;
    if (value == null) return Cell(CellType.z);
    if (value is num) {
      if (value.isFinite) return Cell(CellType.n, value);
      return value.isNaN ? Cell.error(0x0F) : Cell.error(0x07);
    }
    if (value is bool) return Cell(CellType.b, value);
    if (value is DateTime) return Cell(CellType.d, value);
    return Cell(CellType.s, value.toString());
  }

  /// Shallow copy (comments and hyperlink are copied).
  Cell copy() => Cell(t, v, w)
    ..f = f
    ..F = F
    ..z = z
    ..l = l == null ? null : Hyperlink(l!.target, tooltip: l!.tooltip)
    ..c = c == null
        ? null
        : [for (final x in c!) CellComment(x.t, a: x.a, threaded: x.threaded)]
    ..commentsHidden = commentsHidden
    ..h = h
    ..s = s;

  @override
  String toString() {
    final b = StringBuffer('Cell(${t.code}');
    if (v != null) b.write(', v: ${v is String ? '"$v"' : v}');
    if (w != null) b.write(', w: "$w"');
    if (f != null) b.write(', f: $f');
    if (z != null) b.write(', z: $z');
    b.write(')');
    return b.toString();
  }
}
