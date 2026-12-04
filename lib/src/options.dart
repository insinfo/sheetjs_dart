/// Read and write options, with SheetJS names and defaults
/// (`fix_read_opts` / `fix_write_opts`).
library;

/// Options for [XLSX.read] (SheetJS `ParsingOptions`).
class ReadOptions {
  /// Reads formulas into `cell.f` (`cellFormula`, default `true`).
  final bool cellFormula;

  /// Generates `cell.h` with the rich text as HTML (`cellHTML`).
  final bool cellHTML;

  /// Stores the number format in `cell.z` even when it is `General`
  /// (`cellNF`).
  final bool cellNF;

  /// Generates the formatted text `cell.w` (`cellText`, default `true`).
  final bool cellText;

  /// Dates as `DateTime` (`t: 'd'`) instead of serial numbers
  /// (`cellDates`).
  final bool cellDates;

  /// Stores style information in `cell.s` (`cellStyles`).
  final bool cellStyles;

  /// Format used for dates without a format of their own (`dateNF`).
  final String? dateNF;

  /// Creates empty cells (`t: 'z'`) for cells without a value (`sheetStubs`).
  final bool sheetStubs;

  /// Reads at most this number of rows per sheet; 0 = all
  /// (`sheetRows`).
  final int sheetRows;

  /// Reads only the sheet names (`bookSheets`).
  final bool bookSheets;

  /// Reads only the document properties (`bookProps`).
  final bool bookProps;

  /// Reads only these sheets: name, index or list of names/indexes
  /// (`sheets`).
  final Object? sheets;

  /// CSV/text: does not convert numbers and dates, keeps everything as text (`raw`).
  final bool raw;

  /// CSV: field separator; `null` auto-detects (`FS`).
  final String? fs;

  /// Throws an error instead of ignoring unsupported constructs (`WTF`).
  final bool wtf;

  const ReadOptions({
    this.cellFormula = true,
    this.cellHTML = true,
    this.cellNF = false,
    this.cellText = true,
    this.cellDates = false,
    this.cellStyles = false,
    this.dateNF,
    this.sheetStubs = false,
    this.sheetRows = 0,
    this.bookSheets = false,
    this.bookProps = false,
    this.sheets,
    this.raw = false,
    this.fs,
    this.wtf = false,
  });

  /// Whether sheet [index] named [name] should be read.
  bool wantsSheet(int index, String name) {
    final s = sheets;
    if (s == null) return true;
    if (s is int) return s == index;
    if (s is String) return s == name;
    if (s is Iterable) {
      for (final x in s) {
        if (x == index || x == name) return true;
      }
      return false;
    }
    return true;
  }
}

/// Output formats supported by [XLSX.write].
enum BookType {
  xlsx,
  xlsm,
  ods,
  fods,
  csv,
  txt,
  html;

  static BookType parse(String s) => switch (s.toLowerCase()) {
        'xlsx' => xlsx,
        'xlsm' => xlsm,
        'ods' => ods,
        'fods' => fods,
        'csv' => csv,
        'txt' || 'tsv' => txt,
        'html' || 'htm' => html,
        _ => throw ArgumentError('Unsupported output format: $s'),
      };

  /// Single-sheet formats (they use [WriteOptions.sheet]).
  bool get singleSheet => this == csv || this == txt || this == html;

  /// MIME type of the format, for an HTTP `Content-Type` or a browser
  /// download.
  String get mimeType => switch (this) {
        xlsx => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        xlsm => 'application/vnd.ms-excel.sheet.macroEnabled.12',
        ods => 'application/vnd.oasis.opendocument.spreadsheet',
        fods => 'application/vnd.oasis.opendocument.spreadsheet-flat-xml',
        csv => 'text/csv',
        txt => 'text/plain',
        html => 'text/html',
      };

  /// File extension of the format, without the dot.
  String get extension => name;
}

/// Format from the extension of [path] (`.xlsx`, `.xlsm`, `.ods`, `.fods`,
/// `.csv`, `.txt`, `.tsv`, `.html`, `.htm`); `xlsx` when there is none.
BookType bookTypeFromPath(String path) {
  final slash = path.lastIndexOf('/') > path.lastIndexOf(r'\') ? path.lastIndexOf('/') : path.lastIndexOf(r'\');
  final dot = path.lastIndexOf('.');
  return dot <= slash ? BookType.xlsx : BookType.parse(path.substring(dot + 1));
}

/// Options for [XLSX.write] (SheetJS `WritingOptions`).
class WriteOptions {
  /// Format (`bookType`), default `xlsx`.
  final BookType bookType;

  /// Sheet used by single-sheet formats: name or index
  /// (`sheet`).
  final Object? sheet;

  /// Compresses the ZIP parts (`compression`). Unlike SheetJS, the default
  /// is `true`: compression is fast and greatly reduces the file size.
  final bool compression;

  /// DEFLATE level (1 to 9).
  final int compressionLevel;

  /// XLSX: strings in a shared string table (`bookSST`).
  final bool bookSST;

  /// Writes dates as `t: 'd'` when the format supports it (`cellDates`).
  final bool cellDates;

  /// Ignores cell errors when writing (`ignoreEC`), default `true`.
  final bool ignoreEC;

  /// CSV: field separator (`FS`).
  final String fs;

  /// CSV: row separator (`RS`).
  final String rs;

  /// CSV: removes separators at the end of rows (`strip`).
  final bool strip;

  /// CSV: keeps blank rows (`blankrows`).
  final bool blankrows;

  /// CSV: writes a UTF-8 BOM at the start.
  final bool bom;

  const WriteOptions({
    this.bookType = BookType.xlsx,
    this.sheet,
    this.compression = true,
    this.compressionLevel = 6,
    this.bookSST = false,
    this.cellDates = false,
    this.ignoreEC = true,
    this.fs = ',',
    this.rs = '\n',
    this.strip = false,
    this.blankrows = true,
    this.bom = false,
  });
}
