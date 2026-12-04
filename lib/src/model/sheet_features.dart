/// Worksheet features beyond the cells: view (frozen panes, gridlines,
/// zoom), protection, data validation, conditional formatting, page setup,
/// images and tables. Read and written for XLSX.
library;

import 'dart:typed_data';

import 'address.dart';
import 'style.dart';

/// Sheet view (`<sheetView>`): frozen panes, gridlines, zoom...
class SheetView {
  /// Frozen rows at the top (0 = none).
  int frozenRows;

  /// Frozen columns on the left (0 = none).
  int frozenCols;

  /// Shows the gridlines.
  bool showGridLines;

  /// Shows the row and column headers.
  bool showHeaders;

  /// Shows zero values (otherwise the cells look empty).
  bool showZeros;

  /// Right-to-left layout.
  bool rightToLeft;

  /// Zoom in percent (10–400); `null` = 100.
  int? zoom;

  /// Active cell, such as `'B2'`.
  String? activeCell;

  SheetView({
    this.frozenRows = 0,
    this.frozenCols = 0,
    this.showGridLines = true,
    this.showHeaders = true,
    this.showZeros = true,
    this.rightToLeft = false,
    this.zoom,
    this.activeCell,
  });

  /// Whether the view differs from Excel's default.
  bool get isDefault =>
      frozenRows == 0 &&
      frozenCols == 0 &&
      showGridLines &&
      showHeaders &&
      showZeros &&
      !rightToLeft &&
      zoom == null &&
      activeCell == null;
}

/// Sheet protection (SheetJS `!protect`).
///
/// Unlike the OOXML attributes, every flag means "the user **is allowed** to
/// do this while the sheet is protected". The defaults match Excel's: only
/// selecting cells is allowed.
class SheetProtection {
  /// Password; stored with Excel's legacy 16-bit hash, which is not
  /// cryptographic protection, only a deterrent.
  String? password;

  /// Legacy hash read from the file (`password` attribute, hex), kept when
  /// re-writing a sheet whose [password] is unknown.
  String? passwordHash;

  bool selectLockedCells;
  bool selectUnlockedCells;
  bool formatCells;
  bool formatColumns;
  bool formatRows;
  bool insertColumns;
  bool insertRows;
  bool insertHyperlinks;
  bool deleteColumns;
  bool deleteRows;
  bool sort;
  bool autoFilter;
  bool pivotTables;
  bool editObjects;
  bool editScenarios;

  SheetProtection({
    this.password,
    this.passwordHash,
    this.selectLockedCells = true,
    this.selectUnlockedCells = true,
    this.formatCells = false,
    this.formatColumns = false,
    this.formatRows = false,
    this.insertColumns = false,
    this.insertRows = false,
    this.insertHyperlinks = false,
    this.deleteColumns = false,
    this.deleteRows = false,
    this.sort = false,
    this.autoFilter = false,
    this.pivotTables = false,
    this.editObjects = false,
    this.editScenarios = false,
  });

  /// Excel's legacy password hash (SheetJS
  /// `crypto_CreatePasswordVerifier_Method1`), as 4 hex digits.
  static String legacyHash(String password) {
    final bytes = [for (final c in password.codeUnits) c & 0xFF];
    final arr = [bytes.length, ...bytes];
    var v = 0;
    for (var i = arr.length - 1; i >= 0; i--) {
      final i1 = (v & 0x4000) == 0 ? 0 : 1;
      final i2 = (v << 1) & 0x7FFF;
      v = (i1 | i2) ^ arr[i];
    }
    return (v ^ 0xCE4B).toRadixString(16).toUpperCase().padLeft(4, '0');
  }
}

/// Kind of data validation.
enum ValidationType {
  any('none'),
  whole('whole'),
  decimal('decimal'),
  list('list'),
  date('date'),
  time('time'),
  textLength('textLength'),
  custom('custom');

  final String xml;
  const ValidationType(this.xml);

  static ValidationType fromXml(String? v) {
    for (final t in values) {
      if (t.xml == v) return t;
    }
    return any;
  }
}

/// Comparison operator of validations and conditional formatting.
enum CompareOperator {
  between,
  notBetween,
  equal,
  notEqual,
  greaterThan,
  lessThan,
  greaterThanOrEqual,
  lessThanOrEqual;

  static CompareOperator? fromXml(String? v) {
    if (v == null) return null;
    for (final o in values) {
      if (o.name == v) return o;
    }
    return null;
  }
}

/// What happens when invalid data is typed.
enum ValidationErrorStyle { stop, warning, information }

/// Data validation rule (`<dataValidation>`).
///
/// [formula1] and [formula2] are formulas without the leading `=`: numbers
/// (`'10'`), references (`'$H$1:$H$5'`), quoted lists (`'"a,b,c"'`) or
/// expressions.
class DataValidation {
  /// Cells the rule applies to.
  List<CellRange> ranges;
  ValidationType type;
  CompareOperator? operator;
  String? formula1;
  String? formula2;
  bool allowBlank;

  /// Shows the in-cell drop-down for [ValidationType.list].
  bool showDropDown;
  bool showInputMessage;
  bool showErrorMessage;
  ValidationErrorStyle errorStyle;
  String? errorTitle;
  String? error;
  String? promptTitle;
  String? prompt;

  DataValidation({
    required this.ranges,
    this.type = ValidationType.any,
    this.operator,
    this.formula1,
    this.formula2,
    this.allowBlank = true,
    this.showDropDown = true,
    this.showInputMessage = true,
    this.showErrorMessage = true,
    this.errorStyle = ValidationErrorStyle.stop,
    this.errorTitle,
    this.error,
    this.promptTitle,
    this.prompt,
  });

  /// Drop-down list with fixed [items] (at most 255 characters in all, an
  /// Excel limit) or, with [source], the values of a range such as
  /// `'Lists!$A$1:$A$10'`.
  factory DataValidation.list(String range, {List<String>? items, String? source, String? error, String? prompt}) {
    if ((items == null) == (source == null)) {
      throw ArgumentError('give items or source');
    }
    return DataValidation(
      ranges: parseRanges(range),
      type: ValidationType.list,
      formula1: items != null ? '"${items.join(',').replaceAll('"', '""')}"' : source,
      error: error,
      prompt: prompt,
    );
  }

  /// Number between [min] and [max] (whole numbers when [whole]).
  factory DataValidation.between(String range, num min, num max, {bool whole = false, String? error}) =>
      DataValidation(
        ranges: parseRanges(range),
        type: whole ? ValidationType.whole : ValidationType.decimal,
        operator: CompareOperator.between,
        formula1: '$min',
        formula2: '$max',
        error: error,
      );

  /// Custom formula that must evaluate to TRUE, relative to the first cell.
  factory DataValidation.custom(String range, String formula, {String? error}) => DataValidation(
        ranges: parseRanges(range),
        type: ValidationType.custom,
        formula1: formula.startsWith('=') ? formula.substring(1) : formula,
        error: error,
      );
}

/// Value of a color scale or data bar point (`<cfvo>`).
class CfValue {
  /// `min`, `max`, `num`, `percent`, `percentile` or `formula`.
  final String type;
  final String? value;
  const CfValue(this.type, [this.value]);

  static const CfValue min = CfValue('min');
  static const CfValue max = CfValue('max');
  static const CfValue p50 = CfValue('percentile', '50');
}

/// Conditional formatting rule (`<cfRule>`).
class CfRule {
  /// OOXML type: `cellIs`, `expression`, `containsText`, `notContainsText`,
  /// `beginsWith`, `endsWith`, `containsBlanks`, `duplicateValues`,
  /// `uniqueValues`, `top10`, `aboveAverage`, `colorScale`, `dataBar`...
  String type;
  CompareOperator? operator;

  /// Formulas without the leading `=`.
  List<String> formulas;

  /// Text of the text rules.
  String? text;

  /// Format applied when the rule matches (font, fill, border and number
  /// format; the alignment is ignored).
  CellStyle? style;

  /// Points of `colorScale` and `dataBar`.
  List<CfValue> cfvos;

  /// Colors of `colorScale` (one per point) or of `dataBar` (one).
  List<SheetColor> colors;

  /// `top10`: rank, percent and bottom.
  int? rank;
  bool percent;
  bool bottom;

  /// Does not evaluate the next rules when this one matches.
  bool stopIfTrue;

  /// Priority (1 = first). `null` = order of the list.
  int? priority;

  CfRule({
    required this.type,
    this.operator,
    List<String>? formulas,
    this.text,
    this.style,
    List<CfValue>? cfvos,
    List<SheetColor>? colors,
    this.rank,
    this.percent = false,
    this.bottom = false,
    this.stopIfTrue = false,
    this.priority,
  })  : formulas = formulas ?? [],
        cfvos = cfvos ?? [],
        colors = colors ?? [];

  /// Compares the cell value with [formula1] (and [formula2]).
  factory CfRule.cellIs(CompareOperator op, String formula1, CellStyle style, [String? formula2]) =>
      CfRule(type: 'cellIs', operator: op, formulas: [formula1, if (formula2 != null) formula2], style: style);

  /// Formula relative to the top-left cell of the range, such as
  /// `'MOD(ROW(),2)=0'` or `'$C2>100'`.
  factory CfRule.expression(String formula, CellStyle style) => CfRule(
      type: 'expression', formulas: [formula.startsWith('=') ? formula.substring(1) : formula], style: style);

  /// Cell text contains [text] (case-insensitive).
  factory CfRule.containsText(String text, CellStyle style) =>
      CfRule(type: 'containsText', text: text, style: style);

  /// Repeated values in the range.
  factory CfRule.duplicateValues(CellStyle style) => CfRule(type: 'duplicateValues', style: style);

  /// The [rank] largest (or smallest, with [bottom]) values.
  factory CfRule.top(int rank, CellStyle style, {bool bottom = false, bool percent = false}) =>
      CfRule(type: 'top10', rank: rank, bottom: bottom, percent: percent, style: style);

  /// Two- or three-color scale from the minimum to the maximum.
  factory CfRule.colorScale(List<SheetColor> colors) {
    if (colors.length != 2 && colors.length != 3) throw ArgumentError('2 or 3 colors');
    return CfRule(
      type: 'colorScale',
      cfvos: colors.length == 2 ? [CfValue.min, CfValue.max] : [CfValue.min, CfValue.p50, CfValue.max],
      colors: colors,
    );
  }

  /// Data bar in [color].
  factory CfRule.dataBar(SheetColor color) =>
      CfRule(type: 'dataBar', cfvos: [CfValue.min, CfValue.max], colors: [color]);
}

/// Conditional formatting of a set of ranges.
class ConditionalFormat {
  List<CellRange> ranges;
  List<CfRule> rules;

  ConditionalFormat(this.ranges, this.rules);

  /// From an A1 range (or several separated by spaces).
  ConditionalFormat.range(String range, this.rules) : ranges = parseRanges(range);
}

/// Page orientation.
enum PageOrientation { portrait, landscape }

/// Print setup (`<pageSetup>`, `<printOptions>`, `<headerFooter>`).
class PageSetup {
  PageOrientation? orientation;

  /// Paper size code: 1 = Letter, 5 = Legal, 8 = A3, 9 = A4, 11 = A5.
  int? paperSize;

  /// Scale in percent (10–400).
  int? scale;

  /// Fits the print to this number of pages wide (0 = automatic). Setting
  /// [fitToWidth] or [fitToHeight] enables "fit to page".
  int? fitToWidth;
  int? fitToHeight;

  bool centerHorizontally;
  bool centerVertically;
  bool printGridLines;
  bool printHeadings;

  /// Header and footer with Excel codes (`&P` page, `&N` pages, `&D` date,
  /// `&L`/`&C`/`&R` sections...).
  String? header;
  String? footer;

  PageSetup({
    this.orientation,
    this.paperSize,
    this.scale,
    this.fitToWidth,
    this.fitToHeight,
    this.centerHorizontally = false,
    this.centerVertically = false,
    this.printGridLines = false,
    this.printHeadings = false,
    this.header,
    this.footer,
  });

  static const int letter = 1;
  static const int legal = 5;
  static const int a3 = 8;
  static const int a4 = 9;
  static const int a5 = 11;

  bool get fitToPage => fitToWidth != null || fitToHeight != null;
}

/// Image placed on a sheet (`xl/drawings` + `xl/media`).
class SheetImage {
  /// PNG, JPEG or GIF bytes.
  Uint8List bytes;

  /// Top-left anchor cell (zero-based).
  int row;
  int col;

  /// Size in pixels; `null` = natural size of the image.
  int? width;
  int? height;

  /// Offset inside the anchor cell, in pixels.
  int offsetX;
  int offsetY;

  /// Alternative text.
  String? description;

  SheetImage(this.bytes,
      {required this.row,
      required this.col,
      this.width,
      this.height,
      this.offsetX = 0,
      this.offsetY = 0,
      this.description});

  /// Anchored at an A1 address.
  factory SheetImage.at(String a1, Uint8List bytes, {int? width, int? height, String? description}) {
    final a = decodeCell(a1);
    return SheetImage(bytes, row: a.r, col: a.c, width: width, height: height, description: description);
  }

  /// File extension from the signature: `png`, `jpeg`, `gif` or `bmp`.
  String get extension => imageExtension(bytes);

  /// Natural size (width, height) read from the header, or `null`.
  (int, int)? get naturalSize => imageSize(bytes);
}

/// Excel table (`ListObject`, `xl/tables/tableN.xml`).
///
/// The first row of [range] is the header: the column names come from
/// those cells, which should hold unique text.
class SheetTable {
  CellRange range;

  /// Table name (unique in the workbook, no spaces); `null` = `TableN`.
  String? name;

  /// Built-in style such as `TableStyleMedium2`, `TableStyleLight9`.
  String style;
  bool showRowStripes;
  bool showColumnStripes;
  bool showFirstColumn;
  bool showLastColumn;

  /// Filter buttons on the header.
  bool showFilterButton;

  SheetTable(
    this.range, {
    this.name,
    this.style = 'TableStyleMedium2',
    this.showRowStripes = true,
    this.showColumnStripes = false,
    this.showFirstColumn = false,
    this.showLastColumn = false,
    this.showFilterButton = true,
  });

  /// From an A1 range.
  factory SheetTable.range(String range, {String? name, String style = 'TableStyleMedium2'}) =>
      SheetTable(decodeRange(range), name: name, style: style);
}

/// Ranges separated by spaces or commas (`sqref`): `'A1:B2 D4'`.
List<CellRange> parseRanges(String sqref) => [
      for (final p in sqref.split(RegExp(r'[\s,]+')))
        if (p.isNotEmpty) decodeRange(p.replaceAll(r'$', '')),
    ];

/// `sqref` text of [ranges].
String encodeRanges(List<CellRange> ranges) => ranges.map(encodeRange).join(' ');

/// File extension of an image from its signature.
String imageExtension(Uint8List b) {
  if (b.length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'png';
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return 'jpeg';
  if (b.length >= 6 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return 'gif';
  if (b.length >= 2 && b[0] == 0x42 && b[1] == 0x4D) return 'bmp';
  throw ArgumentError('unsupported image format (PNG, JPEG, GIF or BMP)');
}

/// Size (width, height) in pixels from the image header, or `null`.
(int, int)? imageSize(Uint8List b) {
  int u16be(int i) => (b[i] << 8) | b[i + 1];
  int u16le(int i) => b[i] | (b[i + 1] << 8);
  int u32be(int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
  try {
    switch (imageExtension(b)) {
      case 'png':
        return (u32be(16), u32be(20));
      case 'gif':
        return (u16le(6), u16le(8));
      case 'bmp':
        final w = b[18] | (b[19] << 8) | (b[20] << 16) | (b[21] << 24);
        final h = b[22] | (b[23] << 8) | (b[24] << 16) | (b[25] << 24);
        return (w, h.toSigned(32).abs());
      case 'jpeg':
        var i = 2;
        while (i + 9 < b.length) {
          if (b[i] != 0xFF) return null;
          final m = b[i + 1];
          if (m == 0xFF) {
            i++;
            continue;
          }
          final len = u16be(i + 2);
          if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
            return (u16be(i + 7), u16be(i + 5));
          }
          i += 2 + len;
        }
    }
  } catch (_) {
    return null;
  }
  return null;
}
