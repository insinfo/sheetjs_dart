/// Pure-Dart port of SheetJS (https://sheetjs.com), with no dependencies.
///
/// - [XLSX]: reading ([XLSX.read]) and writing ([XLSX.write]) of XLSX, ODS,
///   FODS, CSV, TXT and HTML.
/// - [XLSX.utils] ([SheetUtils]): `sheetToJson`, `jsonToSheet`,
///   `aoaToSheet`, `sheetToCsv`, `sheetToHtml`, A1 addresses...
/// - [SSF]: number formatting following Excel conventions.
/// - [OdsDocument]: ODS editing that preserves styles and everything left untouched.
///
/// Reading and writing files on disk: `package:sheetjs_dart/io.dart`.
library;

export 'src/model/address.dart';
export 'src/model/cell.dart';
export 'src/model/sheet_features.dart';
export 'src/model/style.dart';
export 'src/model/workbook.dart';
export 'src/model/worksheet.dart';
export 'src/options.dart';
export 'src/ods/ods_document.dart' show OdsDocument, OdsSheet, OdsCell;
export 'src/ssf/dates.dart' show datenum, numdate, parseIsoDate, parseIsoDuration;
export 'src/ssf/ssf.dart';
export 'src/utils/utils.dart' show SheetUtils, escapeHtml, defaultDateFormat;
export 'src/xlsx.dart';
export 'src/xml/dom.dart';
