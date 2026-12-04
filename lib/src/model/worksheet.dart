/// Worksheet, equivalent to SheetJS's `Worksheet` object in dense mode
/// (`ws["!data"]`), which is the fast mode: cells are stored in lists of
/// rows, without a map of `"A1"` strings.
library;

import 'address.dart';
import 'cell.dart';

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
    if (r < 0 || c < 0) throw RangeError('endereço inválido: ($r, $c)');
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
  String toString() => 'WorkSheet(${refString ?? 'vazia'})';
}
