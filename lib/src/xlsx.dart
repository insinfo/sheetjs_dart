/// API principal, equivalente ao objeto `XLSX` do SheetJS
/// (`bits/87_read.js`, `88_write.js`, `95_api.js`).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'formats/csv.dart';
import 'formats/html.dart';
import 'formats/ods_read.dart';
import 'formats/ods_write.dart';
import 'formats/xlsx_read.dart';
import 'formats/xlsx_write.dart';
import 'model/workbook.dart';
import 'model/worksheet.dart';
import 'options.dart';
import 'utils/text.dart';
import 'utils/utils.dart';
import 'zip/zip.dart';

/// Formatos de entrada reconhecidos por [XLSX.read].
enum InputFormat { xlsx, ods, fods, csv, html }

/// Ponto de entrada da biblioteca (o `XLSX` do SheetJS).
///
/// ```dart
/// final wb = XLSX.read(bytes);
/// final rows = XLSX.utils.sheetToJson(wb.sheet(0));
/// final out = XLSX.write(wb, const WriteOptions(bookType: BookType.ods));
/// ```
abstract final class XLSX {
  /// Versão do SheetJS em que o port se baseia.
  static const String version = '0.20.3';

  /// Utilitários (`XLSX.utils`).
  static const SheetUtils utils = SheetUtils();

  /// Detecta o formato de [bytes] pela assinatura e pelo conteúdo.
  static InputFormat? detect(Uint8List bytes) {
    if (ZipArchive.isZip(bytes)) {
      final zip = ZipArchive.decode(bytes);
      return _zipFormat(zip);
    }
    if (bytes.length >= 8 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0) {
      return null; // CFB: XLS binário ou XLSX criptografado
    }
    return _textFormat(utf8DecodeBom(bytes.length > 4096 ? Uint8List.sublistView(bytes, 0, 4096) : bytes));
  }

  static InputFormat? _zipFormat(ZipArchive zip) {
    final mime = zip.find('mimetype');
    if (zip.find('content.xml') != null && (mime == null || mime.text.contains('opendocument'))) {
      return InputFormat.ods;
    }
    if (zip.find('[Content_Types].xml') != null || zip.find('xl/workbook.xml') != null) return InputFormat.xlsx;
    return null;
  }

  static InputFormat _textFormat(String head) {
    var i = 0;
    while (i < head.length && head.codeUnitAt(i) <= 32) {
      i++;
    }
    if (i < head.length && head.codeUnitAt(i) == 60 /* < */) {
      final h = head.substring(i, head.length - i > 2048 ? i + 2048 : head.length).toLowerCase();
      if (h.contains('<office:document')) return InputFormat.fods;
      if (h.contains('<html') || h.contains('<table') || h.contains('<!doctype html') || h.contains('<body')) {
        return InputFormat.html;
      }
    }
    return InputFormat.csv;
  }

  /// Lê uma planilha (`XLSX.read`). [data] pode ser `Uint8List`, `List<int>`
  /// ou `String` (texto já decodificado: CSV, HTML ou FODS).
  static WorkBook read(Object data, [ReadOptions opts = const ReadOptions()]) {
    if (data is String) return _readText(data, opts);
    final bytes = data is Uint8List ? data : Uint8List.fromList(data as List<int>);
    if (ZipArchive.isZip(bytes)) {
      final zip = ZipArchive.decode(bytes);
      switch (_zipFormat(zip)) {
        case InputFormat.ods:
          return parseOds(zip, opts);
        case InputFormat.xlsx:
          return parseXlsx(zip, opts);
        default:
          throw const FormatException('ZIP não reconhecido como XLSX nem ODS');
      }
    }
    if (bytes.length >= 8 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0) {
      throw UnsupportedError('Arquivo CFB (XLS binário ou XLSX protegido por senha) não é suportado');
    }
    if (bytes.length >= 4 && bytes[0] == 0x09 && bytes[1] == 0x08) {
      throw UnsupportedError('Arquivo BIFF (XLS antigo) não é suportado');
    }
    return _readText(utf8DecodeBom(bytes), opts);
  }

  static WorkBook _readText(String str, ReadOptions opts) {
    if (str.isNotEmpty && str.codeUnitAt(0) == 0xFEFF) str = str.substring(1);
    switch (_textFormat(str.length > 4096 ? str.substring(0, 4096) : str)) {
      case InputFormat.fods:
        return parseFods(str, opts);
      case InputFormat.html:
        return htmlToWorkbook(str, opts);
      default:
        final ws = csvToSheet(str, opts);
        final wb = WorkBook(sheetNames: ['Sheet1'], sheets: {'Sheet1': ws});
        wb.sheetProps(0);
        wb.bookType = 'csv';
        return wb;
    }
  }

  static WorkSheet _pickSheet(WorkBook wb, Object? sheet) {
    if (wb.sheetNames.isEmpty) throw StateError('A pasta não tem planilhas');
    final ws = sheet == null ? wb.sheet(0) : wb.sheet(sheet);
    if (ws == null) throw ArgumentError('Planilha não encontrada: $sheet');
    return ws;
  }

  /// Gera o arquivo (`XLSX.write` com `type: "buffer"`).
  static Uint8List write(WorkBook wb, [WriteOptions opts = const WriteOptions()]) {
    switch (opts.bookType) {
      case BookType.xlsx:
      case BookType.xlsm:
        return writeXlsx(wb, opts);
      case BookType.ods:
        return writeOds(wb, opts);
      case BookType.fods:
        return utf8.encode(writeOdsContent(wb, fods: true));
      case BookType.csv:
        return encodeUtf8(
            utils.sheetToCsv(_pickSheet(wb, opts.sheet),
                fs: opts.fs, rs: opts.rs, strip: opts.strip, blankrows: opts.blankrows),
            bom: opts.bom);
      case BookType.txt:
        return encodeUtf16le(utils.sheetToTxt(_pickSheet(wb, opts.sheet), strip: opts.strip, blankrows: opts.blankrows));
      case BookType.html:
        return utf8.encode(utils.sheetToHtml(_pickSheet(wb, opts.sheet)));
    }
  }

  /// Texto do arquivo, para formatos de texto (`XLSX.write` com
  /// `type: "string"`): CSV, TXT (sem a codificação UTF-16), HTML e FODS.
  static String writeString(WorkBook wb, [WriteOptions opts = const WriteOptions(bookType: BookType.csv)]) {
    switch (opts.bookType) {
      case BookType.csv:
        return utils.sheetToCsv(_pickSheet(wb, opts.sheet),
            fs: opts.fs, rs: opts.rs, strip: opts.strip, blankrows: opts.blankrows);
      case BookType.txt:
        return utils.sheetToTxt(_pickSheet(wb, opts.sheet), strip: opts.strip, blankrows: opts.blankrows);
      case BookType.html:
        return utils.sheetToHtml(_pickSheet(wb, opts.sheet));
      case BookType.fods:
        return writeOdsContent(wb, fods: true);
      default:
        throw ArgumentError('${opts.bookType.name} é binário; use XLSX.write');
    }
  }
}
