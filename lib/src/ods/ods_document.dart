/// Editing of ODS files that preserves everything that was not changed.
///
/// SheetJS reads an ODS file into the common model and, when writing, generates
/// a new file: styles, images, validations, conditional formatting and settings
/// are lost. [OdsDocument] edits the `content.xml` itself:
///
/// - only `content.xml` is turned into a tree ([XmlDocument]); the other ZIP
///   parts (styles, images, thumbnail, settings) are copied as already
///   compressed bytes, without decompressing them again;
/// - repeated rows and cells (`number-rows-repeated`,
///   `number-columns-repeated`) are split only at the edited point, so editing
///   row 10 of a sheet with 1,048,576 "empty" rows does not expand them;
/// - the edited cell keeps its style (`table:style-name`), and the displayed
///   text is formatted with the style's number format (via SSF).
///
/// ```dart
/// final doc = OdsDocument.open(bytes);
/// final s = doc.sheet('Data')!;
/// s.setValue('B2', 123.45);
/// s.setValue('C2', 'text');
/// s.setFormula('D2', 'SUM(B2:B10)', cachedValue: 999);
/// final updated = doc.save();
/// ```
library;

import 'dart:typed_data';

import '../formats/ods_formula.dart';
import '../formats/props.dart' show parseOdsMeta;
import '../formats/ods_read.dart';
import '../model/address.dart';
import '../model/cell.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';
import '../utils/utils.dart' show jsNumberToString;
import '../xml/dom.dart';
import '../zip/zip.dart';
import '../formats/ods_write.dart' show writeOds, writeTextP;

const _maxRows = 1048576;
const _maxCols = 16384;

/// A run of repeated elements (rows or cells).
class _Run {
  XmlElement el;
  int start;
  int repeat;
  _Run(this.el, this.start, this.repeat);
}

int _repeatOf(XmlElement el, String attr) {
  final v = el.getAttr(attr);
  if (v == null) return 1;
  final n = int.tryParse(v) ?? 1;
  return n < 1 ? 1 : n;
}

void _setRepeat(XmlElement el, String attr, int n) => el.setAttr(attr, n > 1 ? '$n' : null);

const _rowRepeat = 'table:number-rows-repeated';
const _colRepeat = 'table:number-columns-repeated';

/// Index of runs with binary search by start position.
class _RunIndex {
  final List<_Run> runs;
  _RunIndex(this.runs);

  int get total => runs.isEmpty ? 0 : runs.last.start + runs.last.repeat;

  /// Position in [runs] of the run that contains [i], or -1.
  int find(int i) {
    var lo = 0, hi = runs.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final r = runs[mid];
      if (i < r.start) {
        hi = mid - 1;
      } else if (i >= r.start + r.repeat) {
        lo = mid + 1;
      } else {
        return mid;
      }
    }
    return -1;
  }

  /// Isolates item [i] of run [k] (which contains it) into its own element,
  /// copying the element for the parts before and after it.
  XmlElement isolate(int k, int i, String attr) {
    final run = runs[k];
    if (run.repeat == 1) return run.el;
    final el = run.el;
    final parent = el.parent!;
    final before = i - run.start;
    final after = run.start + run.repeat - 1 - i;
    var idx = parent.children.indexOf(el);
    final newRuns = <_Run>[];
    if (before > 0) {
      final b = el.deepCopy();
      _setRepeat(b, attr, before);
      parent.insert(idx, b);
      idx++;
      newRuns.add(_Run(b, run.start, before));
    }
    _setRepeat(el, attr, 1);
    newRuns.add(_Run(el, i, 1));
    if (after > 0) {
      final a = el.deepCopy();
      _setRepeat(a, attr, after);
      parent.insert(idx + 1, a);
      newRuns.add(_Run(a, i + 1, after));
    }
    runs.replaceRange(k, k + 1, newRuns);
    return el;
  }
}

/// A cell of an [OdsDocument] (a view over the XML element).
class OdsCell {
  /// The `table:table-cell` or `table:covered-table-cell` element.
  final XmlElement element;
  final OdsSheet sheet;

  OdsCell._(this.element, this.sheet);

  /// Covered by a merge (`table:covered-table-cell`).
  bool get isCovered => element.name == 'table:covered-table-cell';

  /// `office:value-type` (`float`, `string`, `date`...), or `null` if empty.
  String? get valueType => element.getAttr('office:value-type');

  /// Name of the cell style.
  String? get styleName => element.getAttr('table:style-name');
  set styleName(String? v) => element.setAttr('table:style-name', v);

  /// Formula in A1 style (without `=`), or `null`.
  String? get formula {
    final f = element.getAttr('table:formula');
    return f == null ? null : odsToCsfFormula(f);
  }

  /// Displayed text (the content of the `<text:p>` elements).
  String get text => _cellText(element);

  /// Value: `num`, `bool`, `DateTime`, `Duration`, `String` or `null`.
  Object? get value {
    final el = element;
    switch (el.getAttr('office:value-type')) {
      case 'float':
      case 'percentage':
      case 'currency':
        final v = el.getAttr('office:value');
        return v == null ? null : (int.tryParse(v) ?? double.tryParse(v));
      case 'boolean':
        return el.getAttr('office:boolean-value') == 'true';
      case 'date':
        return parseIsoDate(el.getAttr('office:date-value') ?? '');
      case 'time':
        final s = parseIsoDuration(el.getAttr('office:time-value') ?? '');
        return s == null ? null : Duration(microseconds: (s * 1e6).round());
      case 'string':
        return el.getAttr('office:string-value') ?? _cellText(el);
      case null:
        final t = _cellText(el);
        return t.isEmpty ? null : t;
    }
    return _cellText(el);
  }

  /// Columns and rows merged starting at this cell.
  int get columnsSpanned => int.tryParse(element.getAttr('table:number-columns-spanned') ?? '') ?? 1;
  int get rowsSpanned => int.tryParse(element.getAttr('table:number-rows-spanned') ?? '') ?? 1;

  @override
  String toString() => 'OdsCell(${valueType ?? 'vazia'}: $text)';
}

/// Text of the `<text:p>` elements of a cell: `text:s`, `text:tab` and
/// `text:line-break` become space, tab and line break; paragraphs are
/// separated by `\n`. Annotations and drawings are left out.
String _cellText(XmlElement cell) {
  final out = StringBuffer();
  var first = true;
  for (final p in cell.elementsNamed('text:p')) {
    if (!first) out.write('\n');
    first = false;
    out.write(_paragraphText(p));
  }
  return out.toString();
}

// Marcadores (área de uso privado) para o que não sofre normalização.
const int _mSpace = 0xE000, _mTab = 0xE001, _mBreak = 0xE002;

/// Text of a `text:p` with the same rules as the reader (`parse_text_p`):
/// tab/CR/LF become spaces, then trim, collapse spaces, and only then expand
/// `text:s`, `text:tab` and `text:line-break`.
String _paragraphText(XmlElement p) {
  final raw = StringBuffer();
  void walk(XmlElement e) {
    for (final c in e.children) {
      if (c is XmlText) {
        raw.write(c.text);
      } else if (c is XmlElement) {
        switch (c.name) {
          case 'text:s':
            final n = int.tryParse(c.getAttr('text:c') ?? '') ?? 1;
            for (var i = 0; i < n; i++) {
              raw.writeCharCode(_mSpace);
            }
          case 'text:tab':
            raw.writeCharCode(_mTab);
          case 'text:line-break':
            raw.writeCharCode(_mBreak);
          case 'office:annotation':
            break;
          default:
            walk(c);
        }
      }
    }
  }

  walk(p);
  final s = raw.toString();
  var i = 0, e = s.length;
  while (i < e && _isTrimSpace(s.codeUnitAt(i))) {
    i++;
  }
  while (e > i && _isTrimSpace(s.codeUnitAt(e - 1))) {
    e--;
  }
  final b = StringBuffer();
  var prevSpace = false;
  for (var k = i; k < e; k++) {
    var c = s.codeUnitAt(k);
    if (c == 9 || c == 10 || c == 13) c = 32;
    if (c == 32) {
      if (prevSpace) continue;
      prevSpace = true;
      b.writeCharCode(32);
      continue;
    }
    prevSpace = false;
    b.writeCharCode(switch (c) { _mSpace => 32, _mTab => 9, _mBreak => 10, _ => c });
  }
  return b.toString();
}

/// Whitespace as defined by JS `String.prototype.trim`.
bool _isTrimSpace(int c) =>
    c == 32 ||
    (c >= 9 && c <= 13) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// A sheet (`table:table`) of an [OdsDocument].
class OdsSheet {
  final OdsDocument doc;

  /// The `table:table` element.
  final XmlElement table;

  _RunIndex? _rowIndex;
  final Expando<_RunIndex> _cellIndex = Expando();

  OdsSheet._(this.doc, this.table);

  /// Sheet name. Renaming does not update formulas that refer to it.
  String get name => table.getAttr('table:name') ?? '';
  set name(String v) {
    if (doc.sheets.any((s) => s != this && s.name == v)) {
      throw ArgumentError('Já existe uma planilha chamada "$v"');
    }
    table.setAttr('table:name', v);
  }

  _RunIndex get _rows {
    final cached = _rowIndex;
    if (cached != null) return cached;
    final runs = <_Run>[];
    var start = 0;
    void walk(XmlElement parent) {
      for (final c in parent.children) {
        if (c is! XmlElement) continue;
        switch (c.name) {
          case 'table:table-row':
            final n = _repeatOf(c, _rowRepeat);
            runs.add(_Run(c, start, n));
            start += n;
          case 'table:table-header-rows':
          case 'table:table-rows':
          case 'table:table-row-group':
            walk(c);
        }
      }
    }

    walk(table);
    return _rowIndex = _RunIndex(runs);
  }

  _RunIndex _cells(XmlElement row) {
    final cached = _cellIndex[row];
    if (cached != null) return cached;
    final runs = <_Run>[];
    var start = 0;
    for (final c in row.children) {
      if (c is! XmlElement) continue;
      if (c.name == 'table:table-cell' || c.name == 'table:covered-table-cell') {
        final n = _repeatOf(c, _colRepeat);
        runs.add(_Run(c, start, n));
        start += n;
      }
    }
    final idx = _RunIndex(runs);
    _cellIndex[row] = idx;
    return idx;
  }

  /// Row [r], isolated into its own element (creating rows if missing).
  XmlElement _rowFor(int r) {
    if (r < 0 || r >= _maxRows) throw RangeError('linha fora do limite: ${r + 1}');
    final idx = _rows;
    final k = idx.find(r);
    if (k < 0) {
      // faltam linhas: completa com uma linha vazia repetida e a linha nova
      final total = idx.total;
      final parent = idx.runs.isEmpty ? table : idx.runs.last.el.parent!;
      var at = idx.runs.isEmpty ? _insertPointForRows() : parent.children.indexOf(idx.runs.last.el) + 1;
      if (r > total) {
        final gap = XmlElement('table:table-row', children: [XmlElement('table:table-cell')]);
        _setRepeat(gap, _rowRepeat, r - total);
        parent.insert(at++, gap);
        idx.runs.add(_Run(gap, total, r - total));
      }
      final row = XmlElement('table:table-row');
      parent.insert(at, row);
      idx.runs.add(_Run(row, r, 1));
      return row;
    }
    final run = idx.runs[k];
    if (run.repeat == 1) return run.el;
    final el = idx.isolate(k, r, _rowRepeat);
    // as cópias novas montam o próprio índice de células; a original muda de
    // repetição, mas as células são as mesmas.
    return el;
  }

  int _insertPointForRows() {
    var at = table.children.length;
    for (var i = 0; i < table.children.length; i++) {
      final c = table.children[i];
      if (c is XmlElement && (c.name == 'table:named-expressions' || c.name == 'table:shapes')) {
        // as linhas vêm antes destes
        if (c.name == 'table:named-expressions') return i;
      }
    }
    return at;
  }

  /// Element of cell ([r], [c]) isolated, creating whatever is missing.
  XmlElement _cellFor(int r, int c) {
    if (c < 0 || c >= _maxCols) throw RangeError('coluna fora do limite: ${c + 1}');
    final row = _rowFor(r);
    final idx = _cells(row);
    final k = idx.find(c);
    if (k < 0) {
      final total = idx.total;
      if (c > total) {
        final gap = XmlElement('table:table-cell');
        _setRepeat(gap, _colRepeat, c - total);
        row.append(gap);
        idx.runs.add(_Run(gap, total, c - total));
      }
      final cell = XmlElement('table:table-cell');
      row.append(cell);
      idx.runs.add(_Run(cell, c, 1));
      return cell;
    }
    return idx.isolate(k, c, _colRepeat);
  }

  /// Element of the cell without changing the document, or `null`.
  XmlElement? _peek(int r, int c) {
    final ri = _rows;
    final k = ri.find(r);
    if (k < 0) return null;
    final ci = _cells(ri.runs[k].el);
    final j = ci.find(c);
    return j < 0 ? null : ci.runs[j].el;
  }

  /// Cell at `A1`, without changing the document. `null` if it lies outside
  /// the existing rows/columns.
  OdsCell? cell(String a1) {
    final a = decodeCell(a1);
    return cellAt(a.r, a.c);
  }

  /// Cell at zero-based ([r], [c]), without changing the document.
  OdsCell? cellAt(int r, int c) {
    final el = _peek(r, c);
    return el == null ? null : OdsCell._(el, this);
  }

  /// Value of the cell (`null` if empty). See [OdsCell.value].
  Object? getValue(String a1) => cell(a1)?.value;

  /// Writes [value] to `A1`, keeping the cell style.
  ///
  /// [value] may be `num`, `String`, `bool`, `DateTime`, `Duration`, `null`
  /// (clears the cell) or a model [Cell] (with formula, hyperlink, comments).
  /// [styleName] changes the style; [keepFormula] keeps the existing formula
  /// (useful to update only the cached value).
  OdsCell setValue(String a1, Object? value, {String? styleName, bool keepFormula = false}) {
    final a = decodeCell(a1);
    return setValueAt(a.r, a.c, value, styleName: styleName, keepFormula: keepFormula);
  }

  /// Same as [setValue], with zero-based row and column.
  OdsCell setValueAt(int r, int c, Object? value, {String? styleName, bool keepFormula = false}) {
    final el = _cellFor(r, c);
    if (el.name == 'table:covered-table-cell') {
      throw StateError('A célula ${encodeCellRC(r, c)} está coberta por uma mesclagem');
    }
    if (styleName != null) el.setAttr('table:style-name', styleName);
    _writeValue(el, value, keepFormula: keepFormula);
    return OdsCell._(el, this);
  }

  /// Writes the formula [formula] (A1 style, with or without `=`) to `A1`.
  /// [cachedValue] is the result shown until the sheet is recalculated;
  /// provide it whenever possible, because LibreOffice, by default, does not
  /// recalculate ODS files on open.
  OdsCell setFormula(String a1, String formula, {Object? cachedValue, String? styleName}) {
    final a = decodeCell(a1);
    final el = _cellFor(a.r, a.c);
    if (el.name == 'table:covered-table-cell') {
      throw StateError('A célula $a1 está coberta por uma mesclagem');
    }
    if (styleName != null) el.setAttr('table:style-name', styleName);
    _writeValue(el, cachedValue);
    el.setAttr('table:formula', csfToOdsFormula(formula));
    return OdsCell._(el, this);
  }

  /// Clears the cell (keeps the style).
  void clear(String a1) => setValue(a1, null);

  /// Writes a hyperlink to `A1` with the current text (or [text]).
  void setHyperlink(String a1, String target, {String? text}) {
    final cur = cell(a1);
    final c = Cell(CellType.s, text ?? cur?.text ?? target)..l = Hyperlink(target);
    setValue(a1, c);
  }

  /// Writes a comment (annotation) to `A1`, replacing the previous one.
  void setComment(String a1, String text, {String? author, bool visible = false}) {
    final a = decodeCell(a1);
    final el = _cellFor(a.r, a.c);
    el.children.removeWhere((n) => n is XmlElement && n.name == 'office:annotation');
    final ann = XmlElement('office:annotation');
    if (visible) ann.setAttr('office:display', 'true');
    if (author != null) ann.append(XmlElement('dc:creator', children: [XmlText(author)]));
    for (final line in text.split('\n')) {
      ann.append(XmlElement('text:p', children: [XmlText(line)]));
    }
    el.insert(0, ann);
  }

  /// Writes the [rows] matrix starting at [origin] (`sheet_add_aoa`).
  void addRows(List<List<Object?>> rows, {String origin = 'A1'}) {
    final o = decodeCell(origin);
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      for (var j = 0; j < row.length; j++) {
        setValueAt(o.r + i, o.c + j, row[j]);
      }
    }
  }

  /// Appends [values] on the row after the last used one, starting at column
  /// [startColumn] (zero-based).
  int appendRow(List<Object?> values, {int startColumn = 0}) {
    final used = usedRange();
    final r = used == null ? 0 : used.e.r + 1;
    for (var j = 0; j < values.length; j++) {
      setValueAt(r, startColumn + j, values[j]);
    }
    return r;
  }

  /// Inserts [count] empty rows before row [at] (zero-based). The new rows
  /// copy the style of row [at]. Formulas are not adjusted.
  void insertRows(int at, int count) {
    if (count <= 0) return;
    final row = _rowFor(at);
    final copy = XmlElement('table:table-row');
    final st = row.getAttr('table:style-name');
    if (st != null) copy.setAttr('table:style-name', st);
    final cellStyleRun = <XmlElement>[];
    for (final c in row.elements) {
      if (c.name != 'table:table-cell' && c.name != 'table:covered-table-cell') continue;
      final e = XmlElement('table:table-cell');
      final cs = c.getAttr('table:style-name');
      if (cs != null) e.setAttr('table:style-name', cs);
      final rep = c.getAttr(_colRepeat);
      if (rep != null) e.setAttr(_colRepeat, rep);
      cellStyleRun.add(e);
    }
    for (final e in cellStyleRun) {
      copy.append(e);
    }
    _setRepeat(copy, _rowRepeat, count);
    final parent = row.parent!;
    parent.insert(parent.children.indexOf(row), copy);
    _rowIndex = null;
    _trimRows();
  }

  /// Removes [count] rows starting at [at] (zero-based). Formulas are not
  /// adjusted.
  void deleteRows(int at, int count) {
    if (count <= 0) return;
    final idx = _rows;
    if (at >= idx.total) return;
    final end = at + count > idx.total ? idx.total : at + count;
    // isola o começo e o fim do intervalo
    _rowFor(at);
    if (end < idx.total) _rowFor(end);
    final ri = _rows;
    final toRemove = <XmlElement>[];
    for (final run in ri.runs) {
      if (run.start >= at && run.start < end) toRemove.add(run.el);
    }
    for (final el in toRemove) {
      el.parent!.children.remove(el);
      el.parent = null;
    }
    _rowIndex = null;
  }

  /// Removes repeated rows that would exceed the 1,048,576 limit after an
  /// insertion (LibreOffice rejects larger sheets).
  void _trimRows() {
    var idx = _rows;
    var over = idx.total - _maxRows;
    while (over > 0 && idx.runs.isNotEmpty) {
      final last = idx.runs.last;
      if (last.repeat > over) {
        _setRepeat(last.el, _rowRepeat, last.repeat - over);
        break;
      }
      over -= last.repeat;
      last.el.parent!.children.remove(last.el);
      _rowIndex = null;
      idx = _rows;
    }
    _rowIndex = null;
  }

  /// Merges [range] (`"A1:C2"`): the first cell receives the spans and the
  /// others become `covered-table-cell`. With [keepHidden] (the default, like
  /// LibreOffice's "keep the contents of the hidden cells") their content is
  /// kept and comes back with [unmerge]; without it, the content is discarded.
  void merge(String range, {bool keepHidden = true}) {
    final rg = decodeRange(range);
    final top = _cellFor(rg.s.r, rg.s.c);
    top.setAttr('table:number-columns-spanned', '${rg.colCount}');
    top.setAttr('table:number-rows-spanned', '${rg.rowCount}');
    for (var r = rg.s.r; r <= rg.e.r; r++) {
      for (var c = rg.s.c; c <= rg.e.c; c++) {
        if (r == rg.s.r && c == rg.s.c) continue;
        final el = _cellFor(r, c);
        el.name = 'table:covered-table-cell';
        el.removeAttr('table:number-columns-spanned');
        el.removeAttr('table:number-rows-spanned');
        if (keepHidden) continue;
        for (final a in const [
          'office:value-type', 'office:value', 'office:date-value', 'office:time-value',
          'office:boolean-value', 'office:string-value', 'calcext:value-type', 'table:formula',
        ]) {
          el.removeAttr(a);
        }
        el.clear();
      }
    }
  }

  /// Undoes the merge that starts at [a1].
  void unmerge(String a1) {
    final a = decodeCell(a1);
    final top = _cellFor(a.r, a.c);
    final cs = int.tryParse(top.getAttr('table:number-columns-spanned') ?? '') ?? 1;
    final rs = int.tryParse(top.getAttr('table:number-rows-spanned') ?? '') ?? 1;
    top.removeAttr('table:number-columns-spanned');
    top.removeAttr('table:number-rows-spanned');
    for (var r = a.r; r < a.r + rs; r++) {
      for (var c = a.c; c < a.c + cs; c++) {
        final el = _peek(r, c);
        if (el != null && el.name == 'table:covered-table-cell') {
          // isola antes de renomear, para não afetar a faixa repetida inteira
          _cellFor(r, c).name = 'table:table-cell';
        }
      }
    }
  }

  /// Range with content (value, text or formula), or `null`.
  CellRange? usedRange() {
    var sr = -1, er = -1, sc = 1 << 30, ec = -1;
    for (final run in _rows.runs) {
      final ci = _cells(run.el);
      for (final cr in ci.runs) {
        final el = cr.el;
        final has = el.getAttr('office:value-type') != null ||
            el.getAttr('table:formula') != null ||
            el.children.any((n) => n is XmlElement && n.name == 'text:p');
        if (!has) continue;
        if (sr < 0) sr = run.start;
        er = run.start + run.repeat - 1;
        if (cr.start < sc) sc = cr.start;
        if (cr.start + cr.repeat - 1 > ec) ec = cr.start + cr.repeat - 1;
      }
    }
    return sr < 0 ? null : CellRange.fromBounds(sr, sc, er, ec);
  }

  /// Converts to the [WorkSheet] model (this sheet only).
  WorkSheet toWorkSheet([ReadOptions opts = const ReadOptions()]) {
    final wb = doc.toWorkBook(opts);
    return wb.sheets[name] ?? WorkSheet();
  }

  /// Rows as lists of values (`sheet_to_json` with `header: 1`).
  List<List<Object?>> toRows() {
    final used = usedRange();
    if (used == null) return [];
    final out = <List<Object?>>[];
    for (var r = 0; r <= used.e.r; r++) {
      final row = <Object?>[];
      for (var c = 0; c <= used.e.c; c++) {
        row.add(cellAt(r, c)?.value);
      }
      while (row.isNotEmpty && row.last == null) {
        row.removeLast();
      }
      out.add(row);
    }
    return out;
  }

  // ---------------------------------------------------------------------

  static const _valueAttrs = [
    'office:value-type',
    'office:value',
    'office:date-value',
    'office:time-value',
    'office:boolean-value',
    'office:string-value',
    'office:currency',
    'calcext:value-type',
  ];

  void _writeValue(XmlElement el, Object? value, {bool keepFormula = false}) {
    final oldType = el.getAttr('office:value-type');
    final oldCurrency = el.getAttr('office:currency');
    for (final a in _valueAttrs) {
      el.removeAttr(a);
    }
    if (!keepFormula) el.removeAttr('table:formula');
    // remove parágrafos e hiperlinks antigos; mantém anotações e desenhos
    el.children.removeWhere((n) => n is XmlElement && n.name == 'text:p');
    el.children.removeWhere((n) => n is XmlText);

    Hyperlink? link;
    List<CellComment>? comments;
    var v = value;
    String? text;
    if (v is Cell) {
      final cell = v;
      if (cell.f != null) el.setAttr('table:formula', csfToOdsFormula(cell.f!));
      link = cell.l;
      comments = cell.c;
      text = cell.w;
      v = switch (cell.t) {
        CellType.z => null,
        CellType.e => _ErrorValue(cell.w ?? errorCodes[cell.v] ?? '#N/A'),
        _ => cell.v,
      };
    }
    final calc = doc._hasCalcext;
    void type(String t) {
      el.setAttr('office:value-type', t);
      if (calc) el.setAttr('calcext:value-type', t);
    }

    if (v == null) {
      // vazia
    } else if (v is num) {
      if (!v.isFinite) {
        type('string');
        el.setAttr('office:string-value', '');
        if (calc) el.setAttr('calcext:value-type', 'error');
        el.setAttr('table:formula', v.isNaN ? 'of:=#NUM!' : 'of:=1/0');
        text = v.isNaN ? '#NUM!' : '#DIV/0!';
      } else {
        final t = (oldType == 'percentage' || oldType == 'currency') ? oldType! : 'float';
        type(t);
        el.setAttr('office:value', jsNumberToString(v));
        if (t == 'currency' && oldCurrency != null) el.setAttr('office:currency', oldCurrency);
        text ??= _display(el, v);
      }
    } else if (v is bool) {
      type('boolean');
      el.setAttr('office:boolean-value', v ? 'true' : 'false');
      text ??= v ? 'TRUE' : 'FALSE';
    } else if (v is DateTime) {
      type('date');
      final iso = _isoDate(v);
      el.setAttr('office:date-value', iso);
      text ??= _display(el, datenum(v), dateDefault: iso);
    } else if (v is Duration) {
      type('time');
      el.setAttr('office:time-value', _isoDuration(v));
      text ??= _display(el, v.inMicroseconds / 86400e6, timeDefault: true);
    } else if (v is _ErrorValue) {
      type('string');
      el.setAttr('office:string-value', '');
      if (calc) el.setAttr('calcext:value-type', 'error');
      el.setAttr('table:formula', el.getAttr('table:formula') ?? (v.code == '#N/A' ? 'of:=NA()' : 'of:=${v.code}'));
      text = v.code;
    } else {
      type('string');
      text = v.toString();
    }

    if (comments != null && comments.isNotEmpty) {
      el.children.removeWhere((n) => n is XmlElement && n.name == 'office:annotation');
      final ann = XmlElement('office:annotation');
      final author = comments.first.a;
      if (author != null) ann.append(XmlElement('dc:creator', children: [XmlText(author)]));
      for (final cm in comments) {
        ann.append(XmlElement('text:p', children: [XmlText(cm.t)]));
      }
      el.insert(0, ann);
    }

    if (text != null && (v != null || text.isNotEmpty)) {
      for (final p in _paragraphs(text, link)) {
        el.append(p);
      }
    }
  }

  /// Text in `<text:p>` with spaces, tabs and line breaks encoded.
  List<XmlElement> _paragraphs(String text, Hyperlink? link) {
    final out = <XmlElement>[];
    for (final line in text.split('\n')) {
      final xml = '<text:p>${writeTextP(line)}</text:p>';
      final p = XmlDocument.parse(xml).root;
      if (link != null) {
        var target = link.target;
        if (target.startsWith('#')) target = '#${csfToOds3D(target.substring(1))}';
        final a = XmlElement('text:a', attributes: {'xlink:href': target, 'xlink:type': 'simple'});
        for (final c in List.of(p.children)) {
          a.append(c);
        }
        p.clear();
        p.append(a);
      }
      out.add(p);
    }
    return out;
  }

  String _display(XmlElement el, num v, {String? dateDefault, bool timeDefault = false}) {
    final st = el.getAttr('table:style-name') ?? _columnDefaultStyle(el);
    final fmt = st == null ? null : doc._cellFormats[st];
    try {
      if (fmt != null && fmt != 'General') return SSF.format(fmt, v);
      if (dateDefault != null) return SSF.format('dd/mm/yyyy', v);
      if (timeDefault) return SSF.format('hh:mm:ss', v);
      return SSF.general(v);
    } catch (_) {
      return dateDefault ?? jsNumberToString(v);
    }
  }

  String? _columnDefaultStyle(XmlElement cell) {
    final row = cell.parent;
    if (row == null) return null;
    final ci = _cells(row);
    var col = -1;
    for (final r in ci.runs) {
      if (identical(r.el, cell)) {
        col = r.start;
        break;
      }
    }
    if (col < 0) return null;
    var c = 0;
    String? found;
    void walk(XmlElement parent) {
      for (final ch in parent.elements) {
        if (found != null || c > col) return;
        switch (ch.name) {
          case 'table:table-column':
            final n = _repeatOf(ch, _colRepeat);
            if (col >= c && col < c + n) {
              found = ch.getAttr('table:default-cell-style-name');
              c = col + 1;
              return;
            }
            c += n;
          case 'table:table-columns':
          case 'table:table-header-columns':
          case 'table:table-column-group':
            walk(ch);
        }
      }
    }

    walk(table);
    return found;
  }

  static String _isoDate(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    final date = '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
    if (d.hour == 0 && d.minute == 0 && d.second == 0 && d.millisecond == 0) return date;
    final ms = d.millisecond > 0 ? '.${d.millisecond.toString().padLeft(3, '0')}' : '';
    return '${date}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}$ms';
  }

  static String _isoDuration(Duration d) {
    final neg = d.isNegative;
    final a = neg ? -d : d;
    final h = a.inHours;
    final m = a.inMinutes % 60;
    final us = a.inMicroseconds % 60000000;
    final s = us % 1000000 == 0 ? '${us ~/ 1000000}'.padLeft(2, '0') : (us / 1e6).toStringAsFixed(6).padLeft(9, '0');
    return '${neg ? '-' : ''}PT${h.toString().padLeft(2, '0')}H${m.toString().padLeft(2, '0')}M${s}S';
  }

  @override
  String toString() => 'OdsSheet($name)';
}

class _ErrorValue {
  final String code;
  const _ErrorValue(this.code);
}

/// An ODS document opened for editing.
class OdsDocument {
  final ZipArchive _zip;

  /// Tree of `content.xml`.
  final XmlDocument content;

  /// Parts replaced or added (path → bytes).
  final Map<String, Uint8List> _replaced = {};

  /// Cell style → number format in Excel notation.
  final Map<String, String> _cellFormats = {};

  final Map<String, String> _numberStyles;

  late final XmlElement _spreadsheet;
  final List<OdsSheet> sheets = [];
  late final bool _hasCalcext;

  OdsDocument._(this._zip, this.content, this._numberStyles) {
    final body = content.root.firstNamed('office:body');
    final ss = body?.firstNamed('office:spreadsheet');
    if (ss == null) throw const FormatException('O documento não é uma planilha ODS');
    _spreadsheet = ss;
    _hasCalcext = content.root.getAttr('xmlns:calcext') != null;
    for (final t in ss.elementsNamed('table:table')) {
      sheets.add(OdsSheet._(this, t));
    }
    _indexCellStyles();
  }

  /// Opens an ODS file.
  factory OdsDocument.open(Uint8List bytes) {
    final zip = ZipArchive.decode(bytes);
    final mime = zip.find('mimetype');
    if (mime != null && !mime.text.contains('opendocument.spreadsheet')) {
      throw FormatException('Não é uma planilha ODS: ${mime.text}');
    }
    final c = zip.find('content.xml');
    if (c == null) throw const FormatException('ODS sem content.xml');
    final xml = c.text;
    final nfm = <String, String>{};
    final styles = zip.find('styles.xml');
    if (styles != null) parseOdsNumberStyles(styles.text, nfm);
    _collectNumberStyles(xml, nfm);
    return OdsDocument._(zip, XmlDocument.parse(xml), nfm);
  }

  /// Creates a new ODS document from a model workbook.
  factory OdsDocument.fromWorkBook(WorkBook wb) => OdsDocument.open(writeOds(wb, const WriteOptions(bookType: BookType.ods)));

  /// Reads only the `number:*-style` elements from [xml] (without scanning the tables).
  static void _collectNumberStyles(String xml, Map<String, String> nfm) {
    final start = xml.indexOf('<office:automatic-styles');
    if (start < 0) return;
    final end = xml.indexOf('</office:automatic-styles>', start);
    if (end < 0) return;
    parseOdsNumberStyles(xml.substring(start, end), nfm);
  }

  void _indexCellStyles() {
    void scan(XmlElement? styles) {
      if (styles == null) return;
      for (final st in styles.elementsNamed('style:style')) {
        if (st.getAttr('style:family') != 'table-cell') continue;
        final name = st.getAttr('style:name');
        final ds = st.getAttr('style:data-style-name');
        if (name != null && ds != null && _numberStyles[ds] != null) _cellFormats[name] = _numberStyles[ds]!;
      }
    }

    scan(content.root.firstNamed('office:automatic-styles'));
    final s = _zip.find('styles.xml');
    if (s != null) {
      final doc = XmlDocument.parse(s.text);
      scan(doc.root.firstNamed('office:styles'));
      scan(doc.root.firstNamed('office:automatic-styles'));
    }
  }

  /// Sheet names, in order.
  List<String> get sheetNames => [for (final s in sheets) s.name];

  /// Sheet by name or index.
  OdsSheet? sheet(Object nameOrIndex) {
    if (nameOrIndex is int) return nameOrIndex >= 0 && nameOrIndex < sheets.length ? sheets[nameOrIndex] : null;
    for (final s in sheets) {
      if (s.name == nameOrIndex) return s;
    }
    return null;
  }

  /// Cell style → number format (Excel) known in the document.
  Map<String, String> get cellFormats => Map.unmodifiable(_cellFormats);

  /// Appends an empty sheet (at the end or at [index]).
  OdsSheet addSheet(String name, {int? index}) {
    if (sheet(name) != null) throw ArgumentError('Já existe uma planilha chamada "$name"');
    final t = XmlElement('table:table', attributes: {'table:name': name});
    final ta = _tableStyleName();
    if (ta != null) t.setAttr('table:style-name', ta);
    t.append(XmlElement('table:table-column'));
    t.append(XmlElement('table:table-row', children: [XmlElement('table:table-cell')]));
    final pos = index == null || index >= sheets.length ? sheets.length : index;
    int at;
    if (pos < sheets.length) {
      at = _spreadsheet.children.indexOf(sheets[pos].table);
    } else if (sheets.isNotEmpty) {
      at = _spreadsheet.children.indexOf(sheets.last.table) + 1;
    } else {
      at = _spreadsheet.children.length;
    }
    _spreadsheet.insert(at, t);
    final s = OdsSheet._(this, t);
    sheets.insert(pos, s);
    return s;
  }

  String? _tableStyleName() {
    for (final s in sheets) {
      final st = s.table.getAttr('table:style-name');
      if (st != null) return st;
    }
    return null;
  }

  /// Removes the sheet (by name or index).
  void removeSheet(Object nameOrIndex) {
    final s = sheet(nameOrIndex);
    if (s == null) throw ArgumentError('Planilha não encontrada: $nameOrIndex');
    if (sheets.length == 1) throw StateError('O documento precisa de ao menos uma planilha');
    _spreadsheet.children.remove(s.table);
    sheets.remove(s);
  }

  /// Replaces (or adds) a part of the package, such as an image.
  void putFile(String path, Uint8List data) => _replaced[path] = data;

  /// Current `content.xml`, serialized.
  String contentXml() => content.toXmlString();

  /// Converts the document to the [WorkBook] model (using the fast reader).
  WorkBook toWorkBook([ReadOptions opts = const ReadOptions()]) {
    final wb = parseOdsContent(contentXml(), opts, Map.of(_numberStyles));
    final meta = _zip.find('meta.xml');
    if (meta != null) wb.props = parseOdsMetaSafe(meta.text);
    wb.bookType = 'ods';
    return wb;
  }

  /// Generates the ODS file. The `mimetype` goes first and uncompressed, as
  /// the format requires; unchanged parts are copied without recompressing.
  /// With [dropThumbnail], the old thumbnail (which does not reflect the edits)
  /// is removed from the package and the manifest.
  Uint8List save({int level = 6, bool dropThumbnail = false}) {
    final z = ZipWriter();
    z.addString('mimetype', 'application/vnd.oasis.opendocument.spreadsheet', compress: false);
    final written = <String>{'mimetype'};
    for (final e in _zip.entries) {
      final name = e.name;
      if (written.contains(name)) continue;
      if (dropThumbnail && name.startsWith('Thumbnails/')) continue;
      written.add(name);
      if (name == 'content.xml') {
        z.addString(name, contentXml(), level: level);
      } else if (_replaced.containsKey(name)) {
        z.addFile(name, _replaced[name]!, level: level);
      } else if (dropThumbnail && name == 'META-INF/manifest.xml') {
        final m = e.text.replaceAll(RegExp(r'<manifest:file-entry[^>]*Thumbnails/[^>]*/>\s*'), '');
        z.addString(name, m, level: level);
      } else {
        z.addEntry(e);
      }
    }
    _replaced.forEach((name, data) {
      if (!written.contains(name)) z.addFile(name, data, level: level);
    });
    return z.finish();
  }
}

/// Error-tolerant [parseOdsMeta].
DocumentProperties? parseOdsMetaSafe(String xml) {
  try {
    return parseOdsMeta(xml);
  } catch (_) {
    return null;
  }
}
