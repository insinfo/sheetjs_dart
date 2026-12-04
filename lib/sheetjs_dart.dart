/// Port em Dart puro do SheetJS (https://sheetjs.com), sem dependências.
///
/// - [XLSX]: leitura ([XLSX.read]) e escrita ([XLSX.write]) de XLSX, ODS,
///   FODS, CSV, TXT e HTML.
/// - [XLSX.utils] ([SheetUtils]): `sheetToJson`, `jsonToSheet`,
///   `aoaToSheet`, `sheetToCsv`, `sheetToHtml`, endereços A1...
/// - [SSF]: formatação de números no padrão do Excel.
/// - [OdsDocument]: edição de ODS preservando estilos e o que não foi tocado.
///
/// Leitura e gravação de arquivos em disco: `package:sheetjs_dart/io.dart`.
library;

export 'src/model/address.dart';
export 'src/model/cell.dart';
export 'src/model/workbook.dart';
export 'src/model/worksheet.dart';
export 'src/options.dart';
export 'src/ods/ods_document.dart' show OdsDocument, OdsSheet, OdsCell;
export 'src/ssf/dates.dart' show datenum, numdate, parseIsoDate, parseIsoDuration;
export 'src/ssf/ssf.dart';
export 'src/utils/utils.dart' show SheetUtils, escapeHtml, defaultDateFormat;
export 'src/xlsx.dart';
export 'src/xml/dom.dart';
