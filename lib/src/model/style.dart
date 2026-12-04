/// Cell styles for XLSX: font, fill, border, alignment and protection.
///
/// SheetJS Community Edition only reads the fill of a cell (`cell.s`) and
/// does not write styles; this port reads (with `cellStyles: true`) and
/// writes the full style in [Cell.s] / [Cell.style].
///
/// All classes are immutable and have value equality, so the same style can
/// be shared by thousands of cells: the writer deduplicates them.
library;

/// A color: RGB, theme color (with tint) or legacy indexed color.
class SheetColor {
  /// `RRGGBB` or `AARRGGBB` in hex, without `#` (upper case).
  final String? rgb;

  /// Theme color index (0 = light 1/background, 1 = dark 1/text, 4–9 =
  /// accents...).
  final int? theme;

  /// Tint applied to [theme] (-1.0 darker to 1.0 lighter).
  final double? tint;

  /// Legacy palette index (64 = system foreground).
  final int? indexed;

  /// Automatic (system) color.
  final bool auto;

  const SheetColor._(this.rgb, this.theme, this.tint, this.indexed, this.auto);

  /// RGB color from `'RRGGBB'`, `'#RRGGBB'` or `'AARRGGBB'`.
  factory SheetColor(String hex) {
    var s = hex.startsWith('#') ? hex.substring(1) : hex;
    if (s.length == 3) s = '${s[0]}${s[0]}${s[1]}${s[1]}${s[2]}${s[2]}';
    if ((s.length != 6 && s.length != 8) || int.tryParse(s, radix: 16) == null) {
      throw ArgumentError.value(hex, 'hex', 'expected RRGGBB or AARRGGBB');
    }
    return SheetColor._(s.toUpperCase(), null, null, null, false);
  }

  /// RGB color from its components (0–255).
  factory SheetColor.fromRgb(int r, int g, int b) => SheetColor._(
      [r, g, b].map((x) => (x & 255).toRadixString(16).padLeft(2, '0')).join().toUpperCase(), null, null, null, false);

  /// Theme color, optionally with a [tint].
  const SheetColor.theme(int index, {double? tint}) : this._(null, index, tint, null, false);

  /// Legacy indexed color.
  const SheetColor.indexed(int index) : this._(null, null, null, index, false);

  /// Automatic color.
  const SheetColor.automatic() : this._(null, null, null, null, true);

  static const SheetColor black = SheetColor._('FF000000', null, null, null, false);
  static const SheetColor white = SheetColor._('FFFFFFFF', null, null, null, false);
  static const SheetColor red = SheetColor._('FFFF0000', null, null, null, false);
  static const SheetColor green = SheetColor._('FF00B050', null, null, null, false);
  static const SheetColor blue = SheetColor._('FF0070C0', null, null, null, false);
  static const SheetColor yellow = SheetColor._('FFFFFF00', null, null, null, false);
  static const SheetColor orange = SheetColor._('FFFFC000', null, null, null, false);
  static const SheetColor gray = SheetColor._('FF808080', null, null, null, false);
  static const SheetColor lightGray = SheetColor._('FFD9D9D9', null, null, null, false);

  /// [rgb] as `AARRGGBB` (opaque when the alpha is missing), or `null`.
  String? get argb => rgb == null ? null : (rgb!.length == 6 ? 'FF$rgb' : rgb);

  /// The color as a CSS `#RRGGBB`, when it is an RGB color.
  String? get css => rgb == null ? null : '#${rgb!.substring(rgb!.length - 6)}';

  @override
  bool operator ==(Object other) =>
      other is SheetColor &&
      other.argb == argb &&
      other.theme == theme &&
      other.tint == tint &&
      other.indexed == indexed &&
      other.auto == auto;

  @override
  int get hashCode => Object.hash(argb, theme, tint, indexed, auto);

  @override
  String toString() => rgb != null
      ? 'SheetColor($rgb)'
      : theme != null
          ? 'SheetColor.theme($theme${tint == null ? '' : ', tint: $tint'})'
          : indexed != null
              ? 'SheetColor.indexed($indexed)'
              : 'SheetColor.automatic()';
}

/// Underline style (`<u val>`).
enum Underline {
  none('none'),
  single('single'),
  doubleLine('double'),
  singleAccounting('singleAccounting'),
  doubleAccounting('doubleAccounting');

  /// Value in the XML.
  final String xml;
  const Underline(this.xml);

  static Underline? fromXml(String? v) {
    if (v == null) return null;
    for (final u in values) {
      if (u.xml == v) return u;
    }
    return null;
  }
}

/// Superscript / subscript (`<vertAlign val>`).
enum FontVerticalAlign {
  baseline,
  superscript,
  subscript;

  static FontVerticalAlign? fromXml(String? v) => switch (v) {
        'baseline' => baseline,
        'superscript' => superscript,
        'subscript' => subscript,
        _ => null,
      };
}

/// Font. Fields left `null` take the workbook default (Calibri 11, text
/// color) when written.
class CellFont {
  final String? name;

  /// Size in points.
  final double? size;
  final bool bold;
  final bool italic;
  final bool strike;
  final Underline? underline;
  final SheetColor? color;
  final FontVerticalAlign? verticalAlign;

  /// Font family (`2` = swiss/sans-serif, `1` = roman/serif, `3` = modern).
  final int? family;

  /// Theme font scheme: `minor` (body) or `major` (headings).
  final String? scheme;

  const CellFont({
    this.name,
    this.size,
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.underline,
    this.color,
    this.verticalAlign,
    this.family,
    this.scheme,
  });

  CellFont copyWith({
    String? name,
    double? size,
    bool? bold,
    bool? italic,
    bool? strike,
    Underline? underline,
    SheetColor? color,
    FontVerticalAlign? verticalAlign,
    int? family,
    String? scheme,
  }) =>
      CellFont(
        name: name ?? this.name,
        size: size ?? this.size,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        strike: strike ?? this.strike,
        underline: underline ?? this.underline,
        color: color ?? this.color,
        verticalAlign: verticalAlign ?? this.verticalAlign,
        family: family ?? this.family,
        scheme: scheme ?? this.scheme,
      );

  @override
  bool operator ==(Object other) =>
      other is CellFont &&
      other.name == name &&
      other.size == size &&
      other.bold == bold &&
      other.italic == italic &&
      other.strike == strike &&
      other.underline == underline &&
      other.color == color &&
      other.verticalAlign == verticalAlign &&
      other.family == family &&
      other.scheme == scheme;

  @override
  int get hashCode => Object.hash(name, size, bold, italic, strike, underline, color, verticalAlign, family, scheme);

  @override
  String toString() => 'CellFont(${[
        if (name != null) name,
        if (size != null) '${size}pt',
        if (bold) 'bold',
        if (italic) 'italic',
        if (strike) 'strike',
        if (underline != null) 'underline: ${underline!.xml}',
        if (color != null) '$color',
      ].join(', ')})';
}

/// Fill pattern (`<patternFill patternType>`).
enum FillPattern {
  none,
  solid,
  mediumGray,
  darkGray,
  lightGray,
  darkHorizontal,
  darkVertical,
  darkDown,
  darkUp,
  darkGrid,
  darkTrellis,
  lightHorizontal,
  lightVertical,
  lightDown,
  lightUp,
  lightGrid,
  lightTrellis,
  gray125,
  gray0625;

  static FillPattern? fromXml(String? v) {
    if (v == null) return null;
    for (final p in values) {
      if (p.name == v) return p;
    }
    return null;
  }
}

/// Cell fill (background).
class CellFill {
  final FillPattern pattern;

  /// Pattern foreground color: for [FillPattern.solid], the background color
  /// of the cell.
  final SheetColor? fgColor;

  /// Pattern background color.
  final SheetColor? bgColor;

  const CellFill({this.pattern = FillPattern.solid, this.fgColor, this.bgColor});

  /// Solid background in [color].
  const CellFill.solid(SheetColor color)
      : pattern = FillPattern.solid,
        fgColor = color,
        bgColor = null;

  @override
  bool operator ==(Object other) =>
      other is CellFill && other.pattern == pattern && other.fgColor == fgColor && other.bgColor == bgColor;

  @override
  int get hashCode => Object.hash(pattern, fgColor, bgColor);

  @override
  String toString() => 'CellFill(${pattern.name}${fgColor == null ? '' : ', $fgColor'})';
}

/// Line style of a border.
enum BorderStyle {
  none('none'),
  thin('thin'),
  medium('medium'),
  thick('thick'),
  dashed('dashed'),
  dotted('dotted'),
  doubleLine('double'),
  hair('hair'),
  mediumDashed('mediumDashed'),
  dashDot('dashDot'),
  mediumDashDot('mediumDashDot'),
  dashDotDot('dashDotDot'),
  mediumDashDotDot('mediumDashDotDot'),
  slantDashDot('slantDashDot');

  /// Value in the XML.
  final String xml;
  const BorderStyle(this.xml);

  static BorderStyle? fromXml(String? v) {
    if (v == null) return null;
    for (final b in values) {
      if (b.xml == v) return b;
    }
    return null;
  }
}

/// One side of a border.
class BorderSide {
  final BorderStyle style;
  final SheetColor? color;

  const BorderSide([this.style = BorderStyle.thin, this.color]);

  @override
  bool operator ==(Object other) => other is BorderSide && other.style == style && other.color == color;

  @override
  int get hashCode => Object.hash(style, color);

  @override
  String toString() => 'BorderSide(${style.xml}${color == null ? '' : ', $color'})';
}

/// Cell borders.
class CellBorder {
  final BorderSide? left;
  final BorderSide? right;
  final BorderSide? top;
  final BorderSide? bottom;
  final BorderSide? diagonal;
  final bool diagonalUp;
  final bool diagonalDown;

  const CellBorder({
    this.left,
    this.right,
    this.top,
    this.bottom,
    this.diagonal,
    this.diagonalUp = false,
    this.diagonalDown = false,
  });

  /// The same [side] on the four edges.
  const CellBorder.all(BorderSide side)
      : left = side,
        right = side,
        top = side,
        bottom = side,
        diagonal = null,
        diagonalUp = false,
        diagonalDown = false;

  @override
  bool operator ==(Object other) =>
      other is CellBorder &&
      other.left == left &&
      other.right == right &&
      other.top == top &&
      other.bottom == bottom &&
      other.diagonal == diagonal &&
      other.diagonalUp == diagonalUp &&
      other.diagonalDown == diagonalDown;

  @override
  int get hashCode => Object.hash(left, right, top, bottom, diagonal, diagonalUp, diagonalDown);

  @override
  String toString() => 'CellBorder(left: $left, right: $right, top: $top, bottom: $bottom)';
}

/// Horizontal alignment.
enum HorizontalAlign {
  general,
  left,
  center,
  right,
  fill,
  justify,
  centerContinuous,
  distributed;

  static HorizontalAlign? fromXml(String? v) {
    if (v == null) return null;
    for (final a in values) {
      if (a.name == v) return a;
    }
    return null;
  }
}

/// Vertical alignment.
enum VerticalAlign {
  top,
  center,
  bottom,
  justify,
  distributed;

  static VerticalAlign? fromXml(String? v) {
    if (v == null) return null;
    for (final a in values) {
      if (a.name == v) return a;
    }
    return null;
  }
}

/// Text alignment in the cell.
class CellAlignment {
  final HorizontalAlign? horizontal;
  final VerticalAlign? vertical;
  final bool wrapText;
  final bool shrinkToFit;

  /// Rotation in degrees: 0–90 counterclockwise, 91–180 clockwise
  /// (`90 + degrees`), 255 = vertical stacked text.
  final int? textRotation;

  /// Indentation level.
  final int? indent;

  const CellAlignment({
    this.horizontal,
    this.vertical,
    this.wrapText = false,
    this.shrinkToFit = false,
    this.textRotation,
    this.indent,
  });

  bool get isEmpty =>
      horizontal == null && vertical == null && !wrapText && !shrinkToFit && textRotation == null && indent == null;

  @override
  bool operator ==(Object other) =>
      other is CellAlignment &&
      other.horizontal == horizontal &&
      other.vertical == vertical &&
      other.wrapText == wrapText &&
      other.shrinkToFit == shrinkToFit &&
      other.textRotation == textRotation &&
      other.indent == indent;

  @override
  int get hashCode => Object.hash(horizontal, vertical, wrapText, shrinkToFit, textRotation, indent);

  @override
  String toString() => 'CellAlignment(${[
        if (horizontal != null) horizontal!.name,
        if (vertical != null) 'v: ${vertical!.name}',
        if (wrapText) 'wrap',
        if (textRotation != null) 'rotation: $textRotation',
        if (indent != null) 'indent: $indent',
      ].join(', ')})';
}

/// Complete cell style.
///
/// ```dart
/// const header = CellStyle(
///   font: CellFont(bold: true, color: SheetColor.white),
///   fill: CellFill.solid(SheetColor.blue),
///   alignment: CellAlignment(horizontal: HorizontalAlign.center),
///   border: CellBorder.all(BorderSide(BorderStyle.thin)),
/// );
/// ws['A1'] = Cell.string('Name')..style = header;
/// ```
///
/// The number format is [Cell.z]; [numFmt] is used only when the cell has
/// no `z` of its own (and in conditional formatting).
class CellStyle {
  final CellFont? font;
  final CellFill? fill;
  final CellBorder? border;
  final CellAlignment? alignment;
  final String? numFmt;

  /// Cell locked when the sheet is protected (Excel's default is `true`).
  final bool locked;

  /// Formula hidden when the sheet is protected.
  final bool hidden;

  const CellStyle({
    this.font,
    this.fill,
    this.border,
    this.alignment,
    this.numFmt,
    this.locked = true,
    this.hidden = false,
  });

  /// Copy with the given parts replaced.
  CellStyle copyWith({
    CellFont? font,
    CellFill? fill,
    CellBorder? border,
    CellAlignment? alignment,
    String? numFmt,
    bool? locked,
    bool? hidden,
  }) =>
      CellStyle(
        font: font ?? this.font,
        fill: fill ?? this.fill,
        border: border ?? this.border,
        alignment: alignment ?? this.alignment,
        numFmt: numFmt ?? this.numFmt,
        locked: locked ?? this.locked,
        hidden: hidden ?? this.hidden,
      );

  @override
  bool operator ==(Object other) =>
      other is CellStyle &&
      other.font == font &&
      other.fill == fill &&
      other.border == border &&
      other.alignment == alignment &&
      other.numFmt == numFmt &&
      other.locked == locked &&
      other.hidden == hidden;

  @override
  int get hashCode => Object.hash(font, fill, border, alignment, numFmt, locked, hidden);

  @override
  String toString() => 'CellStyle(${[
        if (font != null) '$font',
        if (fill != null) '$fill',
        if (border != null) '$border',
        if (alignment != null) '$alignment',
        if (numFmt != null) 'numFmt: $numFmt',
        if (!locked) 'unlocked',
        if (hidden) 'hidden',
      ].join(', ')})';
}
