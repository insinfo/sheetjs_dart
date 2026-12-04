/// Spreadsheet utilities, equivalent to SheetJS `XLSX.utils`
/// (`bits/90_utils.js` and `bits/27_csfutils.js`).
///
/// | SheetJS | Dart |
/// | --- | --- |
/// | `book_new` | [SheetUtils.bookNew] |
/// | `book_append_sheet` | [SheetUtils.bookAppendSheet] |
/// | `book_set_sheet_visibility` | [SheetUtils.bookSetSheetVisibility] |
/// | `aoa_to_sheet` / `sheet_add_aoa` | [SheetUtils.aoaToSheet] / [SheetUtils.sheetAddAoa] |
/// | `json_to_sheet` / `sheet_add_json` | [SheetUtils.jsonToSheet] / [SheetUtils.sheetAddJson] |
/// | `sheet_to_json` | [SheetUtils.sheetToJson] |
/// | `sheet_to_csv` / `sheet_to_txt` | [SheetUtils.sheetToCsv] / [SheetUtils.sheetToTxt] |
/// | `sheet_to_html` | [SheetUtils.sheetToHtml] |
/// | `sheet_to_formulae` | [SheetUtils.sheetToFormulae] |
/// | `format_cell` | [SheetUtils.formatCell] |
/// | `encode_cell`, `decode_range`... | [SheetUtils.encodeCell], [SheetUtils.decodeRange]... |
/// | `cell_set_number_format` | [SheetUtils.cellSetNumberFormat] |
/// | `cell_set_hyperlink` / `cell_set_internal_link` | [SheetUtils.cellSetHyperlink] / [SheetUtils.cellSetInternalLink] |
/// | `cell_add_comment` | [SheetUtils.cellAddComment] |
/// | `sheet_set_array_formula` | [SheetUtils.sheetSetArrayFormula] |
library;

import '../model/address.dart' as a;
import '../model/address.dart' show CellAddress, CellRange;
import '../model/cell.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';

/// Marks an "argument not provided" (the JS `undefined`).
class _Undefined {
  const _Undefined();
}

const Object _undefined = _Undefined();

/// Default date format (`table_fmt[14]`).
const String defaultDateFormat = 'm/d/yy';

class SheetUtils {
  const SheetUtils();

  // ---------------------------------------------------------------------
  // Addresses
  // ---------------------------------------------------------------------

  String encodeCol(int col) => a.encodeCol(col);
  int decodeCol(String col) => a.decodeCol(col);
  String encodeRow(int row) => a.encodeRow(row);
  int decodeRow(String row) => a.decodeRow(row);
  String encodeCell(CellAddress cell) => a.encodeCell(cell);
  CellAddress decodeCell(String cell) => a.decodeCell(cell);
  String encodeRange(CellRange range) => a.encodeRange(range);
  CellRange decodeRange(String range) => a.decodeRange(range);

  // ---------------------------------------------------------------------
  // Workbooks
  // ---------------------------------------------------------------------

  /// Empty workbook (`book_new`). With [sheet], the sheet is appended right away.
  WorkBook bookNew([WorkSheet? sheet, String? name]) {
    final wb = WorkBook();
    if (sheet != null) bookAppendSheet(wb, sheet, name);
    return wb;
  }

  /// Appends [ws] (`book_append_sheet`). Without [name], uses `SheetN`. With
  /// [roll], a duplicate name gets a numeric suffix instead of throwing.
  /// Returns the name used.
  String bookAppendSheet(WorkBook wb, WorkSheet ws, [String? name, bool roll = false]) {
    var i = 1;
    if (name == null) {
      for (; i <= 0xFFFF; ++i) {
        if (!wb.sheetNames.contains('Sheet$i')) break;
      }
      name = 'Sheet$i';
    } else if (wb.sheetNames.contains(name)) {
      if (!roll) throw ArgumentError('Duplicate sheet name: $name');
      final m = RegExp(r'^(.*?)(\d+)$').firstMatch(name);
      i = m == null ? 2 : int.parse(m.group(2)!);
      final root = m == null ? name : m.group(1)!;
      for (++i; i <= 0xFFFF; ++i) {
        if (!wb.sheetNames.contains('$root$i')) break;
      }
      name = '$root$i';
    }
    checkSheetName(name);
    wb.sheetNames.add(name);
    wb.sheets[name] = ws;
    wb.sheetProps(wb.sheetNames.length - 1);
    return name;
  }

  /// Validates the sheet name against Excel's rules (`check_ws_name`).
  void checkSheetName(String name) {
    if (name.length > 31) throw ArgumentError('Sheet name longer than 31 characters: $name');
    for (final ch in const [r'\', '/', '?', '*', '[', ']', ':']) {
      if (name.contains(ch)) throw ArgumentError('Sheet name cannot contain "$ch": $name');
    }
    if (name.startsWith("'") || name.endsWith("'")) {
      throw ArgumentError('Sheet name cannot start or end with an apostrophe: $name');
    }
    if (name.toLowerCase() == 'history') throw ArgumentError('Reserved sheet name: $name');
  }

  /// [name] turned into a valid sheet name (one that [checkSheetName]
  /// accepts), for names that come from user data such as a report title:
  /// each of `\ / ? * [ ] :` becomes [replacement], spaces and apostrophes
  /// at the ends are dropped, the name is cut at 31 characters, and an empty
  /// or reserved result becomes [fallback].
  ///
  /// A name already in the workbook is not changed here: pass `roll: true` to
  /// [bookAppendSheet] for that.
  String sanitizeSheetName(String name, {String replacement = ' ', String fallback = 'Sheet1'}) {
    var s = name.replaceAll(RegExp(r'[\\/?*\[\]:]'), replacement);
    s = s.replaceAll(RegExp(r"^[\s']+|[\s']+$"), '');
    if (s.length > 31) {
      // do not split a surrogate pair
      final cut = s.codeUnitAt(30) >= 0xD800 && s.codeUnitAt(30) <= 0xDBFF ? 30 : 31;
      s = s.substring(0, cut).replaceAll(RegExp(r"[\s']+$"), '');
    }
    if (s.isEmpty || s.toLowerCase() == 'history') return fallback;
    return s;
  }

  /// Sheet visibility (`book_set_sheet_visibility`):
  /// 0 visible, 1 hidden, 2 "very hidden".
  void bookSetSheetVisibility(WorkBook wb, Object sheet, int visibility) {
    final idx = sheet is int ? sheet : wb.sheetNames.indexOf(sheet as String);
    if (idx < 0 || idx >= wb.sheetNames.length) throw ArgumentError('Sheet not found: $sheet');
    if (visibility < 0 || visibility > 2) throw ArgumentError('Invalid visibility: $visibility');
    wb.sheetProps(idx).hidden = visibility;
  }

  // ---------------------------------------------------------------------
  // Cells
  // ---------------------------------------------------------------------

  /// Formatted text of the cell (`format_cell`). Uses `w` when present;
  /// otherwise formats `v` (or [v]) with `z` and stores the result in `w`.
  String formatCell(Cell? cell, [Object? v = _undefined, String? dateNF]) {
    if (cell == null || cell.t == CellType.z) return '';
    if (cell.w != null) return cell.w!;
    if (cell.t == CellType.d && cell.z == null && dateNF != null) cell.z = dateNF;
    if (cell.t == CellType.e) return errorCodes[cell.v] ?? '${cell.v}';
    return _safeFormatCell(cell, identical(v, _undefined) || v == null ? cell.v : v);
  }

  String _safeFormatCell(Cell cell, Object? v) {
    final isDate = cell.t == CellType.d && v is DateTime;
    final value = isDate ? datenum(v) : v;
    if (cell.z != null) {
      try {
        return cell.w = SSF.format(cell.z!, value);
      } catch (_) {
        // fall back to the default format
      }
    }
    try {
      return cell.w = SSF.format(isDate ? 14 : 0, value);
    } catch (_) {
      return '$v';
    }
  }

  /// Sets the number format (`cell_set_number_format`).
  Cell cellSetNumberFormat(Cell cell, Object fmt) {
    cell.z = fmt is int ? SSF.getTable()[fmt] : fmt as String;
    cell.w = null;
    return cell;
  }

  /// Sets the hyperlink (`cell_set_hyperlink`); `null` removes it.
  Cell cellSetHyperlink(Cell cell, String? target, [String? tooltip]) {
    cell.l = target == null ? null : Hyperlink(target, tooltip: tooltip);
    return cell;
  }

  /// Internal link to `Sheet1!A1` (`cell_set_internal_link`).
  Cell cellSetInternalLink(Cell cell, String range, [String? tooltip]) =>
      cellSetHyperlink(cell, '#$range', tooltip);

  /// Adds a comment (`cell_add_comment`).
  void cellAddComment(Cell cell, String text, [String? author]) {
    (cell.c ??= []).add(CellComment(text, a: author ?? 'SheetJS'));
  }

  /// Array formula over [range] (`sheet_set_array_formula`).
  WorkSheet sheetSetArrayFormula(WorkSheet ws, Object range, String formula, {bool dynamic = false}) {
    final rng = range is String ? a.decodeRange(range) : range as CellRange;
    final rngstr = a.encodeRange(rng);
    for (var r = rng.s.r; r <= rng.e.r; ++r) {
      for (var c = rng.s.c; c <= rng.e.c; ++c) {
        var cell = ws.cellAt(r, c);
        if (cell == null) {
          cell = Cell(CellType.n, 0);
          ws.setCellAt(r, c, cell);
        } else if (cell.t == CellType.z) {
          cell.t = CellType.n;
          cell.v = 0;
        }
        cell.F = rngstr;
        cell.f = null;
      }
    }
    ws.cellAt(rng.s.r, rng.s.c)!.f = formula.startsWith('=') ? formula.substring(1) : formula;
    return ws;
  }

  // ---------------------------------------------------------------------
  // Array of arrays → sheet
  // ---------------------------------------------------------------------

  /// Sheet from a matrix of values (`aoa_to_sheet`).
  WorkSheet aoaToSheet(List<List<Object?>?> data,
          {Object? origin,
          String? dateNF,
          bool cellDates = false,
          bool sheetStubs = false,
          bool nullError = false,
          bool date1904 = false}) =>
      sheetAddAoa(null, data,
          origin: origin,
          dateNF: dateNF,
          cellDates: cellDates,
          sheetStubs: sheetStubs,
          nullError: nullError,
          date1904: date1904);

  /// Writes the [data] matrix to [ws] (`sheet_add_aoa`). [origin] accepts
  /// `"B2"`, [CellAddress], a row number, or -1 to append after the last
  /// row. A `Cell` item is written as is; a `[value, formula]` list writes
  /// the formula.
  WorkSheet sheetAddAoa(WorkSheet? ws, List<List<Object?>?> data,
      {Object? origin,
      String? dateNF,
      bool cellDates = false,
      bool sheetStubs = false,
      bool nullError = false,
      bool date1904 = false}) {
    ws ??= WorkSheet();
    var r0 = 0, c0 = 0;
    if (origin != null) {
      if (origin is int) {
        r0 = origin;
      } else {
        final o = a.toAddress(origin);
        r0 = o.r;
        c0 = o.c;
      }
    }
    final range = CellRange.fromBounds(10000000, 10000000, 0, 0);
    if (ws.ref != null) {
      final cur = ws.ref!;
      range.s.c = cur.s.c;
      range.s.r = cur.s.r;
      range.e.c = cur.e.c > range.e.c ? cur.e.c : range.e.c;
      range.e.r = cur.e.r > range.e.r ? cur.e.r : range.e.r;
      if (r0 == -1) range.e.r = r0 = cur.e.r + 1;
    } else {
      range.s.c = range.e.c = range.s.r = range.e.r = 0;
      if (r0 == -1) r0 = 0;
    }
    final fmtData = dateNF ?? SSF.getTable()[14] ?? defaultDateFormat;
    for (var R = 0; R < data.length; ++R) {
      final dataR = data[R];
      if (dataR == null) continue;
      final rr = r0 + R;
      while (ws.data.length <= rr) {
        ws.data.add(null);
      }
      final row = ws.data[rr] ??= <Cell?>[];
      for (var C = 0; C < dataR.length; ++C) {
        final raw = dataR[C];
        if (identical(raw, _undefined)) continue;
        final cc = c0 + C;
        if (range.s.r > rr) range.s.r = rr;
        if (range.s.c > cc) range.s.c = cc;
        if (range.e.r < rr) range.e.r = rr;
        if (range.e.c < cc) range.e.c = cc;
        Cell cell;
        if (raw is Cell) {
          cell = raw;
        } else {
          Object? v = raw;
          String? f;
          if (v is List) {
            f = v.length > 1 ? v[1]?.toString() : null;
            v = v.isEmpty ? null : v[0];
          }
          if (v == null) {
            if (f != null) {
              cell = Cell(CellType.n);
            } else if (nullError) {
              cell = Cell(CellType.e, 0);
            } else if (!sheetStubs) {
              continue;
            } else {
              cell = Cell(CellType.z);
            }
          } else if (v is num) {
            if (v.isFinite) {
              cell = Cell(CellType.n, v);
            } else if (v.isNaN) {
              cell = Cell(CellType.e, 0x0F);
            } else {
              cell = Cell(CellType.e, 0x07);
            }
          } else if (v is bool) {
            cell = Cell(CellType.b, v);
          } else if (v is DateTime) {
            final serial = datenum(v, date1904: date1904);
            cell = Cell(cellDates ? CellType.d : CellType.n, cellDates ? v : serial)..z = fmtData;
            cell.w = SSF.format(fmtData, serial);
          } else {
            cell = Cell(CellType.s, v.toString());
          }
          if (f != null) cell.f = f.startsWith('=') ? f.substring(1) : f;
        }
        if (row.length <= cc) row.length = cc + 1;
        final old = row[cc];
        if (old != null && old.z != null && raw is! Cell) cell.z ??= old.z;
        row[cc] = cell;
      }
    }
    if (range.s.r <= range.e.r && range.s.c <= range.e.c) ws.ref = range;
    return ws;
  }

  // ---------------------------------------------------------------------
  // JSON → sheet
  // ---------------------------------------------------------------------

  /// Sheet from a list of objects (`json_to_sheet`).
  WorkSheet jsonToSheet(List<Map<String, Object?>> js,
          {List<String>? header,
          bool skipHeader = false,
          Object? origin,
          String? dateNF,
          bool cellDates = false,
          bool nullError = false}) =>
      sheetAddJson(null, js,
          header: header,
          skipHeader: skipHeader,
          origin: origin,
          dateNF: dateNF,
          cellDates: cellDates,
          nullError: nullError);

  /// Writes [js] to [ws] (`sheet_add_json`). The keys become the header, in
  /// the order of [header] and then in the order in which they appear.
  WorkSheet sheetAddJson(WorkSheet? ws, List<Map<String, Object?>> js,
      {List<String>? header,
      bool skipHeader = false,
      Object? origin,
      String? dateNF,
      bool cellDates = false,
      bool nullError = false}) {
    ws ??= WorkSheet();
    final offset = skipHeader ? 0 : 1;
    var r0 = 0, c0 = 0;
    if (origin != null) {
      if (origin is int) {
        r0 = origin;
      } else {
        final o = a.toAddress(origin);
        r0 = o.r;
        c0 = o.c;
      }
    }
    final range = CellRange.fromBounds(0, 0, r0 + js.length - 1 + offset, c0);
    if (ws.ref != null) {
      final cur = ws.ref!;
      if (cur.e.c > range.e.c) range.e.c = cur.e.c;
      if (cur.e.r > range.e.r) range.e.r = cur.e.r;
      if (r0 == -1) {
        r0 = cur.e.r + 1;
        range.e.r = r0 + js.length - 1 + offset;
      }
    } else if (r0 == -1) {
      r0 = 0;
      range.e.r = js.length - 1 + offset;
    }
    final hdr = <String>[...?header];
    final hdrIndex = <String, int>{for (var i = 0; i < hdr.length; i++) hdr[i]: i};
    final fmtData = dateNF ?? SSF.getTable()[14] ?? defaultDateFormat;
    for (var R = 0; R < js.length; ++R) {
      final rr = r0 + R + offset;
      while (ws.data.length <= rr) {
        ws.data.add(null);
      }
      final row = ws.data[rr] ??= <Cell?>[];
      js[R].forEach((k, v) {
        var C = hdrIndex[k];
        if (C == null) {
          C = hdr.length;
          hdr.add(k);
          hdrIndex[k] = C;
        }
        final cc = c0 + C;
        if (row.length <= cc) row.length = cc + 1;
        if (v is Cell) {
          row[cc] = v;
          return;
        }
        var t = CellType.z;
        Object? val = v;
        String? z;
        final old = row[cc];
        if (v is num) {
          t = CellType.n;
        } else if (v is bool) {
          t = CellType.b;
        } else if (v is String) {
          t = CellType.s;
        } else if (v is DateTime) {
          t = cellDates ? CellType.d : CellType.n;
          if (!cellDates) val = datenum(v);
          z = (old != null && old.z != null && SSF.isDate(old.z!)) ? old.z : fmtData;
        } else if (v == null && nullError) {
          t = CellType.e;
          val = 0;
        } else if (v != null) {
          t = CellType.s;
          val = v.toString();
        }
        if (old == null) {
          row[cc] = Cell(t, val)..z = z;
        } else {
          old
            ..t = t
            ..v = val
            ..w = null;
          if (z != null) old.z = z;
        }
      });
    }
    if (c0 + hdr.length - 1 > range.e.c) range.e.c = c0 + hdr.length - 1;
    if (offset == 1) {
      while (ws.data.length <= r0) {
        ws.data.add(null);
      }
      final row = ws.data[r0] ??= <Cell?>[];
      if (row.length < c0 + hdr.length) row.length = c0 + hdr.length;
      for (var C = 0; C < hdr.length; ++C) {
        row[C + c0] = Cell(CellType.s, hdr[C]);
      }
    }
    ws.ref = range;
    return ws;
  }

  // ---------------------------------------------------------------------
  // Sheet → JSON
  // ---------------------------------------------------------------------

  /// Rows of the sheet (`sheet_to_json`).
  ///
  /// [header]: `null` (the first row becomes the keys), `1` (each row is a
  /// `List`), `'A'` (keys are the column letters) or a `List<String>` with
  /// the keys. [range]: `String`, [CellRange] or a starting row number.
  /// [raw] (default `true`) returns the raw values; `false` returns the
  /// formatted text. [defval] fills empty cells. [blankrows] keeps blank rows
  /// (default: only with `header: 1`).
  ///
  /// Numbers with a date format become `DateTime` ("wall-clock" UTC).
  List<dynamic> sheetToJson(WorkSheet? sheet,
      {Object? header,
      Object? range,
      bool raw = true,
      bool? rawNumbers,
      Object? defval = _undefined,
      bool? blankrows,
      bool skipHidden = false,
      String? dateNF,
      bool date1904 = false}) {
    if (sheet == null || sheet.ref == null) return [];
    var hmode = 0;
    if (header == 1) {
      hmode = 1;
    } else if (header == 'A') {
      hmode = 2;
    } else if (header is List) {
      hmode = 3;
    }
    final CellRange r;
    if (range == null) {
      r = sheet.ref!.copy();
    } else if (range is String) {
      r = a.safeDecodeRange(range);
    } else if (range is int) {
      r = sheet.ref!.copy()..s.r = range;
    } else {
      r = (range as CellRange).copy();
    }
    final offset = hmode > 0 ? 0 : 1;
    final hdr = List<Object?>.filled(r.e.c + 1 < 0 ? 0 : r.e.c + 1, null);
    final colinfo = skipHidden ? (sheet.cols ?? const <ColInfo?>[]) : const <ColInfo?>[];
    final rowinfo = skipHidden ? (sheet.rows ?? const <RowInfo?>[]) : const <RowInfo?>[];
    final headerCount = <String, int>{};
    for (var C = r.s.c; C <= r.e.c; ++C) {
      if (C < colinfo.length && (colinfo[C]?.hidden ?? false)) continue;
      switch (hmode) {
        case 1:
          hdr[C] = C - r.s.c;
        case 2:
          hdr[C] = a.encodeCol(C);
        case 3:
          final h = header as List;
          hdr[C] = C - r.s.c < h.length ? h[C - r.s.c] : null;
        default:
          final val = sheet.cellAt(r.s.r, C);
          final v = val == null ? '__EMPTY' : formatCell(val, _undefined, dateNF);
          var vv = v;
          var counter = headerCount[v] ?? 0;
          if (counter == 0) {
            headerCount[v] = 1;
          } else {
            do {
              vv = '${v}_${counter++}';
            } while (headerCount.containsKey(vv));
            headerCount[v] = counter;
            headerCount[vv] = 1;
          }
          hdr[C] = vv;
      }
    }
    final out = <dynamic>[];
    final keepBlank = hmode == 1 ? blankrows != false : blankrows == true;
    final hasDefval = !identical(defval, _undefined);
    for (var R = r.s.r + offset; R <= r.e.r; ++R) {
      if (R < rowinfo.length && (rowinfo[R]?.hidden ?? false)) continue;
      final rowData = R < sheet.data.length ? sheet.data[R] : null;
      final List<Object?>? list = hmode == 1 ? <Object?>[] : null;
      final Map<String, Object?>? map = hmode == 1 ? null : <String, Object?>{};
      var isEmpty = true;
      void put(Object? key, Object? value) {
        if (list != null) {
          final k = key as int;
          while (list.length < k) {
            list.add(null);
          }
          if (list.length == k) {
            list.add(value);
          } else {
            list[k] = value;
          }
        } else {
          map![key.toString()] = value;
        }
      }

      if (rowData != null || hasDefval) {
        for (var C = r.s.c; C <= r.e.c; ++C) {
          final val = rowData != null && C < rowData.length ? rowData[C] : null;
          final key = hdr[C];
          if (val == null) {
            if (!hasDefval) continue;
            if (key != null) put(key, defval);
            continue;
          }
          Object? v = val.v;
          var skip = false;
          switch (val.t) {
            case CellType.z:
              if (v != null) skip = true;
            case CellType.e:
              v = v == 0 ? null : _undefined;
            case CellType.s:
            case CellType.b:
              break;
            case CellType.n:
              if (val.z != null && v is num && SSF.isDate(val.z!)) {
                v = numdate(v, date1904: date1904);
              }
            case CellType.d:
              break;
          }
          if (skip || key == null) continue;
          if (v == null || identical(v, _undefined)) {
            if (val.t == CellType.e && v == null) {
              put(key, null);
            } else if (hasDefval) {
              put(key, defval);
            } else if (raw && v == null) {
              put(key, null);
            } else {
              continue;
            }
          } else {
            final useRaw = val.t == CellType.n && rawNumbers != null ? rawNumbers : raw;
            put(key, useRaw ? v : formatCell(val, v, dateNF));
            isEmpty = false;
          }
        }
      }
      if (!isEmpty || keepBlank) out.add(list ?? map);
    }
    return out;
  }

  /// Same as `sheetToJson(header: 1)`, with the list type.
  List<List<Object?>> sheetToRows(WorkSheet? sheet,
          {Object? range, bool raw = true, Object? defval = _undefined, bool? blankrows}) =>
      sheetToJson(sheet, header: 1, range: range, raw: raw, defval: defval, blankrows: blankrows)
          .cast<List<Object?>>();

  /// Same as [sheetToJson] with a header, with the map type.
  List<Map<String, Object?>> sheetToMaps(WorkSheet? sheet,
          {Object? header, Object? range, bool raw = true, Object? defval = _undefined, bool? blankrows}) =>
      sheetToJson(sheet, header: header, range: range, raw: raw, defval: defval, blankrows: blankrows)
          .cast<Map<String, Object?>>();

  // ---------------------------------------------------------------------
  // Sheet → text
  // ---------------------------------------------------------------------

  /// CSV (`sheet_to_csv`). [fs] separates fields and [rs] separates rows.
  String sheetToCsv(WorkSheet? sheet,
      {String fs = ',',
      String rs = '\n',
      bool strip = false,
      bool blankrows = true,
      bool skipHidden = false,
      bool forceQuotes = false,
      bool rawNumbers = false,
      String? dateNF}) {
    if (sheet == null || sheet.ref == null) return '';
    final r = sheet.ref!;
    final out = StringBuffer();
    final fsc = fs.codeUnitAt(0), rsc = rs.codeUnitAt(0);
    final colinfo = skipHidden ? (sheet.cols ?? const <ColInfo?>[]) : const <ColInfo?>[];
    final rowinfo = skipHidden ? (sheet.rows ?? const <RowInfo?>[]) : const <RowInfo?>[];
    final cols = <bool>[
      for (var C = 0; C <= r.e.c; ++C) !(C < colinfo.length && (colinfo[C]?.hidden ?? false))
    ];
    var w = 0;
    final row = <String>[];
    for (var R = r.s.r; R <= r.e.r; ++R) {
      if (R < rowinfo.length && (rowinfo[R]?.hidden ?? false)) continue;
      row.clear();
      var isEmpty = true;
      final data = R < sheet.data.length ? sheet.data[R] : null;
      for (var C = r.s.c; C <= r.e.c; ++C) {
        if (!cols[C]) continue;
        final val = data != null && C < data.length ? data[C] : null;
        var txt = '';
        if (val == null) {
          txt = '';
        } else if (val.v != null) {
          isEmpty = false;
          txt = rawNumbers && val.t == CellType.n ? '${val.v}' : formatCell(val, _undefined, dateNF);
          for (var i = 0; i < txt.length; ++i) {
            final cc = txt.codeUnitAt(i);
            if (cc == fsc || cc == rsc || cc == 10 || cc == 13 || cc == 34 || forceQuotes) {
              txt = '"${txt.replaceAll('"', '""')}"';
              break;
            }
          }
          if (forceQuotes && txt.isEmpty) txt = '""';
          if (txt == 'ID' && w == 0 && row.isEmpty) txt = '"ID"';
        } else if (val.f != null && val.F == null) {
          isEmpty = false;
          txt = '=${val.f}';
          if (txt.contains(',')) txt = '"${txt.replaceAll('"', '""')}"';
        }
        row.add(txt);
      }
      if (strip) {
        while (row.isNotEmpty && row.last.isEmpty) {
          row.removeLast();
        }
      }
      if (!blankrows && isEmpty) continue;
      if (w++ > 0) out.write(rs);
      out.write(row.join(fs));
    }
    return out.toString();
  }

  /// Tab-separated text (`sheet_to_txt`, without the UTF-16 encoding, which is
  /// left to the `txt` writer).
  String sheetToTxt(WorkSheet? sheet, {bool strip = false, bool blankrows = true}) =>
      sheetToCsv(sheet, fs: '\t', rs: '\n', strip: strip, blankrows: blankrows);

  /// `A1=value` commands (`sheet_to_formulae`). Strings start with `'`.
  List<String> sheetToFormulae(WorkSheet? sheet, {bool values = true}) {
    if (sheet == null || sheet.ref == null) return [];
    final r = sheet.ref!;
    final cmds = <String>[];
    for (var R = r.s.r; R <= r.e.r; ++R) {
      for (var C = r.s.c; C <= r.e.c; ++C) {
        final x = sheet.cellAt(R, C);
        if (x == null) continue;
        var y = a.encodeCellRC(R, C);
        String val;
        if (x.F != null) {
          y = x.F!;
          if (x.f == null) continue;
          if (!y.contains(':')) y = '$y:$y';
        }
        if (x.f != null) {
          val = x.f!;
        } else if (!values) {
          continue;
        } else if (x.t == CellType.z) {
          continue;
        } else if (x.t == CellType.n && x.v != null) {
          val = _numToString(x.v as num);
        } else if (x.t == CellType.b) {
          val = x.v == true ? 'TRUE' : 'FALSE';
        } else if (x.w != null) {
          val = "'${x.w}";
        } else if (x.v == null) {
          continue;
        } else if (x.t == CellType.s) {
          val = "'${x.v}";
        } else {
          val = '${x.v}';
        }
        cmds.add('$y=$val');
      }
    }
    return cmds;
  }

  /// HTML table (`sheet_to_html`).
  String sheetToHtml(WorkSheet sheet, {String? id, bool editable = false, String? header, String? footer}) {
    const htmlBegin =
        '<html><head><meta charset="utf-8"/><title>SheetJS Table Export</title></head><body>';
    const htmlEnd = '</body></html>';
    final out = StringBuffer(header ?? htmlBegin);
    out.write('<table${id != null ? ' id="${escapeHtml(id)}"' : ''}>');
    final r = sheet.ref;
    if (r != null) {
      final merges = sheet.merges;
      for (var R = r.s.r; R <= r.e.r; ++R) {
        out.write('<tr>');
        for (var C = r.s.c; C <= r.e.c; ++C) {
          var rs = 0, cs = 0;
          for (final m in merges) {
            if (m.s.r > R || m.s.c > C) continue;
            if (m.e.r < R || m.e.c < C) continue;
            if (m.s.r < R || m.s.c < C) {
              rs = -1;
              break;
            }
            rs = m.e.r - m.s.r + 1;
            cs = m.e.c - m.s.c + 1;
            break;
          }
          if (rs < 0) continue;
          final coord = a.encodeCellRC(R, C);
          var cell = sheet.cellAt(R, C);
          if (cell != null && cell.t == CellType.n && cell.v is num && !(cell.v as num).isFinite) {
            cell = (cell.v as num).isNaN ? Cell(CellType.e, 0x24, errorCodes[0x24]) : Cell(CellType.e, 0x07, errorCodes[0x07]);
          }
          var w = '';
          if (cell != null && cell.v != null) {
            w = cell.h ?? escapeHtml(cell.w ?? formatCell(cell));
          }
          out.write('<td');
          if (rs > 1) out.write(' rowspan="$rs"');
          if (cs > 1) out.write(' colspan="$cs"');
          if (editable) {
            w = '<span contenteditable="true">$w</span>';
          } else if (cell != null) {
            out.write(' data-t="${cell.t.code}"');
            if (cell.v != null) {
              final v = cell.v;
              out.write(' data-v="${escapeHtml(v is DateTime ? v.toUtc().toIso8601String() : v is num ? _numToString(v) : '$v')}"');
            }
            if (cell.z != null) out.write(' data-z="${escapeHtml(cell.z!)}"');
            if (cell.f != null) out.write(' data-f="${escapeHtml(cell.f!)}"');
            final target = cell.l?.target;
            if (target != null && !target.startsWith('#')) {
              w = '<a href="${escapeHtml(target)}">$w</a>';
            }
          }
          out.write(' id="${id ?? 'sjs'}-$coord">');
          out.write(w);
          out.write('</td>');
        }
        out.write('</tr>');
      }
    }
    out.write('</table>');
    out.write(footer ?? htmlEnd);
    return out.toString();
  }
}

/// A number as JS prints it (`String(1)` = `"1"`, not `"1.0"`).
String _numToString(num v) {
  if (v is int) return v.toString();
  final d = v.toDouble();
  if (d == d.truncateToDouble() && d.abs() < 1e21) return d.toInt().toString();
  return d.toString();
}

/// A number as JS prints it.
String jsNumberToString(num v) => _numToString(v);

/// Escapes HTML (SheetJS `escapehtml`): entities, and line break → `<br/>`.
String escapeHtml(String s) {
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    switch (c) {
      case 38:
        b.write('&amp;');
      case 60:
        b.write('&lt;');
      case 62:
        b.write('&gt;');
      case 34:
        b.write('&quot;');
      case 39:
        b.write('&apos;');
      case 10:
        b.write('<br/>');
      default:
        if (c < 32) {
          b.write('&#x${c.toRadixString(16).padLeft(4, '0')};');
        } else {
          b.writeCharCode(c);
        }
    }
  }
  return b.toString();
}
