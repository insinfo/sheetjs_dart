/// Worksheet, equivalent to SheetJS's `Worksheet` object in dense mode
/// (`ws["!data"]`), which is the fast mode: cells are stored in lists of
/// rows, without a map of `"A1"` strings.
library;

import '../formats/formula_shift.dart' show adjustFormulaRefs;
import '../ssf/dates.dart' show datenum;
import '../ssf/ssf.dart';
import 'address.dart';
import 'cell.dart';
import 'sheet_features.dart';
import 'style.dart';

/// Column properties (`ws["!cols"][C]`).
class ColInfo {
  /// Width in pixels (`wpx`).
  double? wpx;

  /// Width in characters (`wch`).
  double? wch;

  /// Width in Excel's standard unit (`width`, "MDW").
  double? width;

  /// Hidden.
  bool hidden;

  /// Outline (grouping) level.
  int? level;

  ColInfo({this.wpx, this.wch, this.width, this.hidden = false, this.level});
}

/// Row properties (`ws["!rows"][R]`).
class RowInfo {
  /// Height in pixels (`hpx`).
  double? hpx;

  /// Height in points (`hpt`).
  double? hpt;

  /// Hidden.
  bool hidden;

  /// Outline (grouping) level.
  int? level;

  RowInfo({this.hpx, this.hpt, this.hidden = false, this.level});
}

/// A worksheet.
///
/// Cells are stored in [data] (`ws["!data"]`), indexed by zero-based row
/// and column. The used range is [ref] (`ws["!ref"]`).
class WorkSheet {
  /// Sheet rows; each row is a list of cells (`null` = empty).
  final List<List<Cell?>?> data;

  /// Used range (`!ref`). `null` = empty sheet.
  CellRange? ref;

  /// Full range when `sheetRows` truncated the read (`!fullref`).
  CellRange? fullref;

  /// Merged cells (`!merges`).
  List<CellRange> merges = [];

  /// Columns (`!cols`), by index.
  List<ColInfo?>? cols;

  /// Rows (`!rows`), by index.
  List<RowInfo?>? rows;

  /// Autofilter (`!autofilter.ref`).
  CellRange? autofilter;

  /// Print margins (`!margins`), in inches.
  Map<String, double>? margins;

  /// View: frozen panes, gridlines, zoom (XLSX `<sheetView>`).
  SheetView? view;

  /// Tab color.
  SheetColor? tabColor;

  /// Sheet protection (`!protect`).
  SheetProtection? protection;

  /// Data validation rules.
  List<DataValidation> dataValidations = [];

  /// Conditional formatting.
  List<ConditionalFormat> conditionalFormats = [];

  /// Print setup.
  PageSetup? pageSetup;

  /// Print area (written as the `_xlnm.Print_Area` defined name).
  CellRange? printArea;

  /// Rows repeated at the top of each printed page, zero-based and
  /// inclusive (`_xlnm.Print_Titles`).
  (int, int)? printTitleRows;

  /// Columns repeated on the left of each printed page.
  (int, int)? printTitleCols;

  /// Images.
  List<SheetImage> images = [];

  /// Excel tables.
  List<SheetTable> tables = [];

  /// Default column width in characters; `null` = Excel's (8.43).
  double? defaultColWidth;

  /// Default row height in points; `null` = 15.
  double? defaultRowHeight;

  WorkSheet() : data = [];

  WorkSheet.fromData(this.data, {this.ref});

  /// `!ref` as text (`"A1:C10"`), or `null`.
  String? get refString => ref == null ? null : encodeRange(ref!);
  set refString(String? value) =>
      ref = value == null ? null : decodeRange(value);

  /// Cell at [r], [c] (zero-based), or `null`.
  Cell? cellAt(int r, int c) {
    if (r < 0 || r >= data.length) return null;
    final row = data[r];
    if (row == null || c < 0 || c >= row.length) return null;
    return row[c];
  }

  /// Writes the cell at [r], [c]. With [expandRef] (the default), expands
  /// [ref] to include the cell, which SheetJS leaves to the caller.
  void setCellAt(int r, int c, Cell? cell, {bool expandRef = true}) {
    if (r < 0 || c < 0) throw RangeError('invalid address: ($r, $c)');
    while (data.length <= r) {
      data.add(null);
    }
    var row = data[r];
    if (row == null) {
      if (cell == null) return;
      row = data[r] = <Cell?>[];
    }
    if (row.length <= c) {
      if (cell == null) return;
      row.length = c + 1;
    }
    row[c] = cell;
    if (cell != null && expandRef) _expand(r, c);
  }

  void _expand(int r, int c) {
    final rf = ref;
    if (rf == null) {
      ref = CellRange.fromBounds(r, c, r, c);
      return;
    }
    if (r < rf.s.r) rf.s.r = r;
    if (c < rf.s.c) rf.s.c = c;
    if (r > rf.e.r) rf.e.r = r;
    if (c > rf.e.c) rf.e.c = c;
  }

  /// Cell by A1 address (`ws["A1"]`).
  Cell? operator [](String a1) {
    final a = decodeCell(a1);
    return cellAt(a.r, a.c);
  }

  /// Writes the cell by A1 address (`ws["A1"] = cell`), expanding [ref].
  void operator []=(String a1, Cell? cell) {
    final a = decodeCell(a1);
    setCellAt(a.r, a.c, cell);
  }

  /// Deletes the cell.
  void remove(String a1) {
    final a = decodeCell(a1);
    setCellAt(a.r, a.c, null, expandRef: false);
  }

  /// All non-null cells, in row and column order.
  Iterable<(int r, int c, Cell cell)> get cells sync* {
    for (var r = 0; r < data.length; r++) {
      final row = data[r];
      if (row == null) continue;
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        if (cell != null) yield (r, c, cell);
      }
    }
  }

  /// Applies [style] to every cell of [range] (A1, such as `'A1:D1'`),
  /// creating empty cells (`t: 'z'`) where there is none.
  void setStyle(String range, CellStyle? style) {
    final rg = decodeRange(range);
    for (var r = rg.s.r; r <= rg.e.r; r++) {
      for (var c = rg.s.c; c <= rg.e.c; c++) {
        var cell = cellAt(r, c);
        if (cell == null) {
          if (style == null) continue;
          setCellAt(r, c, cell = Cell(CellType.z));
        }
        cell.s = style;
      }
    }
  }

  /// Merges [range] (A1). Overlapping merges are replaced.
  void merge(String range) {
    final rg = decodeRange(range);
    merges.removeWhere((m) => _overlaps(m, rg));
    merges.add(rg);
  }

  /// Removes the merge that contains the cell [a1].
  void unmerge(String a1) {
    final a = decodeCell(a1);
    merges.removeWhere((m) => m.contains(a.r, a.c));
  }

  static bool _overlaps(CellRange a, CellRange b) =>
      a.s.r <= b.e.r && b.s.r <= a.e.r && a.s.c <= b.e.c && b.s.c <= a.e.c;

  /// Column info for [c], created when missing.
  ColInfo column(int c) {
    final list = cols ??= [];
    while (list.length <= c) {
      list.add(null);
    }
    return list[c] ??= ColInfo();
  }

  /// Row info for [r], created when missing.
  RowInfo row(int r) {
    final list = rows ??= [];
    while (list.length <= r) {
      list.add(null);
    }
    return list[r] ??= RowInfo();
  }

  /// Sets the width of column [c] in characters.
  void setColumnWidth(int c, double chars) => column(c)
    ..wch = chars
    ..width = null
    ..wpx = null;

  /// Sets the height of row [r] in points.
  void setRowHeight(int r, double points) => row(r)
    ..hpt = points
    ..hpx = null;

  /// Freezes the first [rows] rows and [cols] columns.
  void freeze({int rows = 0, int cols = 0}) {
    (view ??= SheetView())
      ..frozenRows = rows
      ..frozenCols = cols;
  }

  /// Sets the width of the columns from their content (`cell.w`, or the
  /// value as text), between [minWidth] and [maxWidth] characters. Bold
  /// text counts 10% wider.
  void autoFitColumns({int? first, int? last, double minWidth = 4, double maxWidth = 80, double padding = 2}) {
    final rf = ref;
    if (rf == null) return;
    final from = first ?? rf.s.c, to = last ?? rf.e.c;
    final widths = List<double>.filled(to - from + 1, 0);
    final merged = <int>{};
    for (final m in merges) {
      if (m.s.c != m.e.c) {
        for (var r = m.s.r; r <= m.e.r; r++) {
          merged.add(r * 16384 + m.s.c);
        }
      }
    }
    for (var r = 0; r < data.length; r++) {
      final rowData = data[r];
      if (rowData == null) continue;
      final end = rowData.length - 1 < to ? rowData.length - 1 : to;
      for (var c = from; c <= end; c++) {
        final cell = rowData[c];
        if (cell == null || cell.t == CellType.z) continue;
        if (merged.contains(r * 16384 + c)) continue;
        final text = cell.w ?? _displayText(cell);
        var len = 0;
        var cur = 0;
        for (var i = 0; i < text.length; i++) {
          final ch = text.codeUnitAt(i);
          if (ch == 10) {
            if (cur > len) len = cur;
            cur = 0;
          } else if (ch < 0xDC00 || ch > 0xDFFF) {
            cur++;
          }
        }
        if (cur > len) len = cur;
        // short dates follow the user's locale in Excel (dd/mm/yyyy...)
        if (len < 10 && _isDateCell(cell)) len = 10;
        var w = len.toDouble();
        final st = cell.s;
        if (st is CellStyle) {
          final f = st.font;
          if (f != null) {
            if (f.bold) w *= 1.1;
            if (f.size != null) w *= f.size! / 11;
          }
        }
        if (w > widths[c - from]) widths[c - from] = w;
      }
    }
    for (var i = 0; i < widths.length; i++) {
      var w = widths[i] + padding;
      if (w < minWidth) w = minWidth;
      if (w > maxWidth) w = maxWidth;
      setColumnWidth(from + i, (w * 100).roundToDouble() / 100);
    }
  }

  static bool _isDateCell(Cell cell) {
    if (cell.t == CellType.d) return true;
    if (cell.t != CellType.n) return false;
    final z = cell.z ?? cell.style?.numFmt;
    return z != null && SSF.isDate(z);
  }

  static String _displayText(Cell cell) {
    final v = cell.v;
    final z = cell.z ?? cell.style?.numFmt;
    try {
      if (v is DateTime) return SSF.format(z ?? SSF.getTable()[14]!, datenum(v));
      if (v is num && z != null) return SSF.format(z, v);
    } catch (_) {
      // unsupported format: fall back to the raw value
    }
    return v is double ? _shortNum(v) : v?.toString() ?? '';
  }

  static String _shortNum(double v) {
    final s = v.toStringAsPrecision(11);
    if (!s.contains('.') || s.contains('e')) return s;
    var e = s.length;
    while (s.codeUnitAt(e - 1) == 48) {
      e--;
    }
    if (s.codeUnitAt(e - 1) == 46) e--;
    return s.substring(0, e);
  }

  /// Inserts [count] empty rows before row [at] (zero-based), moving the
  /// cells, row properties, merges, autofilter, validations, conditional
  /// formatting, images, tables and print ranges, and adjusting the
  /// references of the formulas of this sheet that have no sheet prefix or
  /// the prefix [sheetName]. Formulas in other sheets are not changed.
  void insertRows(int at, int count, {String? sheetName}) => _shift(true, at, count, sheetName);

  /// Deletes [count] rows starting at row [at]; see [insertRows].
  void deleteRows(int at, int count, {String? sheetName}) => _shift(true, at, -count, sheetName);

  /// Inserts [count] empty columns before column [at]; see [insertRows].
  void insertColumns(int at, int count, {String? sheetName}) => _shift(false, at, count, sheetName);

  /// Deletes [count] columns starting at column [at]; see [insertRows].
  void deleteColumns(int at, int count, {String? sheetName}) => _shift(false, at, -count, sheetName);

  void _shift(bool byRow, int at, int delta, String? sheetName) {
    if (delta == 0 || at < 0) return;
    final delEnd = at - delta;
    // cells
    if (byRow) {
      if (at < data.length) {
        if (delta > 0) {
          data.insertAll(at, List<List<Cell?>?>.filled(delta, null));
        } else {
          data.removeRange(at, delEnd > data.length ? data.length : delEnd);
        }
      }
      final rs = rows;
      if (rs != null && at < rs.length) {
        if (delta > 0) {
          rs.insertAll(at, List<RowInfo?>.filled(delta, null));
        } else {
          rs.removeRange(at, delEnd > rs.length ? rs.length : delEnd);
        }
      }
    } else {
      for (final row in data) {
        if (row == null || at >= row.length) continue;
        if (delta > 0) {
          row.insertAll(at, List<Cell?>.filled(delta, null));
        } else {
          row.removeRange(at, delEnd > row.length ? row.length : delEnd);
        }
      }
      final cs = cols;
      if (cs != null && at < cs.length) {
        if (delta > 0) {
          cs.insertAll(at, List<ColInfo?>.filled(delta, null));
        } else {
          cs.removeRange(at, delEnd > cs.length ? cs.length : delEnd);
        }
      }
    }
    // formulas
    for (final row in data) {
      if (row == null) continue;
      for (final cell in row) {
        if (cell == null) continue;
        if (cell.f != null) {
          cell.f = adjustFormulaRefs(cell.f!, rows: byRow, at: at, delta: delta, sheet: sheetName);
        }
        if (cell.F != null) {
          final r = _moveRange(decodeRange(cell.F!), byRow, at, delta);
          cell.F = r == null ? null : encodeRange(r);
        }
      }
    }
    // ranges
    List<CellRange> moveAll(List<CellRange> list) =>
        [for (final r in list) _moveRange(r, byRow, at, delta)].whereType<CellRange>().toList();
    merges = moveAll(merges);
    if (autofilter != null) autofilter = _moveRange(autofilter!, byRow, at, delta);
    if (printArea != null) printArea = _moveRange(printArea!, byRow, at, delta);
    for (final dv in dataValidations) {
      dv.ranges = moveAll(dv.ranges);
    }
    dataValidations.removeWhere((dv) => dv.ranges.isEmpty);
    for (final cf in conditionalFormats) {
      cf.ranges = moveAll(cf.ranges);
    }
    conditionalFormats.removeWhere((cf) => cf.ranges.isEmpty);
    tables.removeWhere((t) {
      final r = _moveRange(t.range, byRow, at, delta);
      if (r == null) return true;
      t.range = r;
      return false;
    });
    for (final img in images) {
      final p = byRow ? img.row : img.col;
      if (p < at) continue;
      final np = delta > 0 ? p + delta : (p >= delEnd ? p + delta : at);
      if (byRow) {
        img.row = np;
      } else {
        img.col = np;
      }
    }
    (int, int)? moveBand((int, int)? band, bool mine) {
      if (band == null || !mine) return band;
      final r = _moveSpan(band.$1, band.$2, at, delta);
      return r;
    }

    printTitleRows = moveBand(printTitleRows, byRow);
    printTitleCols = moveBand(printTitleCols, !byRow);
    updateRef();
  }

  static (int, int)? _moveSpan(int s, int e, int at, int delta) {
    final delEnd = at - delta;
    if (delta > 0) {
      return (s >= at ? s + delta : s, e >= at ? e + delta : e);
    }
    final ns = s < at ? s : (s >= delEnd ? s + delta : at);
    final ne = e < at ? e : (e >= delEnd ? e + delta : at - 1);
    return ne < ns ? null : (ns, ne);
  }

  static CellRange? _moveRange(CellRange r, bool byRow, int at, int delta) {
    final span = byRow ? _moveSpan(r.s.r, r.e.r, at, delta) : _moveSpan(r.s.c, r.e.c, at, delta);
    if (span == null) return null;
    return byRow
        ? CellRange.fromBounds(span.$1, r.s.c, span.$2, r.e.c)
        : CellRange.fromBounds(r.s.r, span.$1, r.e.r, span.$2);
  }

  /// Recomputes [ref] from the cells present (useful after deleting
  /// cells). An empty sheet ends up with `ref = null`.
  void updateRef() {
    var sr = -1, sc = 1 << 30, er = -1, ec = -1;
    for (var r = 0; r < data.length; r++) {
      final row = data[r];
      if (row == null) continue;
      for (var c = 0; c < row.length; c++) {
        if (row[c] == null) continue;
        if (sr < 0) sr = r;
        er = r;
        if (c < sc) sc = c;
        if (c > ec) ec = c;
      }
    }
    ref = sr < 0 ? null : CellRange.fromBounds(sr, sc, er, ec);
  }

  @override
  String toString() => 'WorkSheet(${refString ?? 'empty'})';
}
