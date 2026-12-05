/// Reading of XLSX/XLSM (Office Open XML), ported from SheetJS
/// `bits/67_wsxml.js`, `72_wbxml.js`, `42_sstxml.js`, `47_styxml.js`,
/// `57_cmntxml.js` and `85_parsezip.js`.
library;

import '../model/address.dart';
import '../model/cell.dart';
import '../model/sheet_features.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';
import '../xml/escape.dart';
import '../xml/scanner.dart';
import '../zip/zip.dart';
import 'formula_shift.dart';
import 'props.dart';
import 'xlsx_styles.dart';

const String _relOfficeDoc = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument';
const String _relStrictOfficeDoc = 'http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument';

/// A relationship from a `.rels` file.
class _Rel {
  final String id, type, target;
  final bool external;
  _Rel(this.id, this.type, this.target, this.external);
}

/// Absolute path (without a leading `/`) of [target] relative to part [base].
String _resolve(String base, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final dir = base.contains('/') ? base.substring(0, base.lastIndexOf('/')) : '';
  final parts = dir.isEmpty ? <String>[] : dir.split('/');
  for (final p in target.split('/')) {
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (p != '.' && p.isNotEmpty) {
      parts.add(p);
    }
  }
  return parts.join('/');
}

String _relsPath(String part) {
  final i = part.lastIndexOf('/');
  return i < 0 ? '_rels/$part.rels' : '${part.substring(0, i)}/_rels/${part.substring(i + 1)}.rels';
}

Map<String, _Rel> _parseRels(ZipArchive zip, String part) {
  final e = zip.find(_relsPath(part));
  final out = <String, _Rel>{};
  if (e == null) return out;
  final sc = XmlScanner(e.text);
  while (sc.next()) {
    if (!sc.opens || !sc.localIs('Relationship')) continue;
    final id = sc.attr('Id') ?? '';
    final ext = sc.attr('TargetMode') == 'External';
    final target = sc.attr('Target') ?? '';
    out[id] = _Rel(id, sc.attr('Type') ?? '', ext ? target : _resolve(part, target), ext);
  }
  return out;
}

/// `_x000D_` → character (OOXML escape for control characters).
String _unescapeOoxml(String s) {
  if (!s.contains('_x')) return s;
  return s.replaceAllMapped(RegExp(r'_x([0-9A-Fa-f]{4})_'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)));
}

/// Text of an `<si>`/`<is>`/`<text>`: concatenates the `<t>` elements, without
/// the phonetic runs (`<rPh>`). The scanner must be right after the opening tag.
String _readRichText(XmlScanner sc, String endLocal) {
  StringBuffer? b;
  var inPh = false;
  var tFrom = -1;
  var single = true;
  String? only;
  while (sc.next()) {
    final isEnd = sc.isEnd;
    if (sc.localIs('t')) {
      if (sc.isStart) {
        tFrom = sc.tagEnd;
      } else if (isEnd && !inPh && tFrom >= 0) {
        final t = sc.textSince(tFrom);
        if (only == null && single) {
          only = t;
        } else {
          if (single) {
            b = StringBuffer(only ?? '');
            single = false;
          }
          b!.write(t);
        }
        tFrom = -1;
      }
    } else if (sc.localIs('rPh')) {
      if (sc.isStart) inPh = true;
      if (isEnd) inPh = false;
    } else if (isEnd && sc.localIs(endLocal)) {
      break;
    }
  }
  return _unescapeOoxml(single ? (only ?? '') : b!.toString());
}

List<String> _parseSst(String xml) {
  final out = <String>[];
  final sc = XmlScanner(xml);
  while (sc.next()) {
    if (!sc.localIs('si')) continue;
    if (sc.isEmpty) {
      out.add('');
    } else if (sc.isStart) {
      out.add(_readRichText(sc, 'si'));
    }
  }
  return out;
}

/// Implicit formats used by Excel when the id is not in the table
/// (SheetJS `SSFImplicit`).
const Map<int, String> _implicit = {
  5: r'"$"#,##0_);\("$"#,##0\)',
  6: r'"$"#,##0_);[Red]\("$"#,##0\)',
  7: r'"$"#,##0.00_);\("$"#,##0.00\)',
  8: r'"$"#,##0.00_);[Red]\("$"#,##0.00\)',
  23: 'General',
  24: 'General',
  25: 'General',
  26: 'General',
  27: 'm/d/yy',
  28: 'm/d/yy',
  29: 'm/d/yy',
  30: 'm/d/yy',
  31: 'm/d/yy',
  32: 'h:mm:ss',
  33: 'h:mm:ss',
  34: 'h:mm:ss',
  35: 'h:mm:ss',
  36: 'm/d/yy',
  41: r'_(* #,##0_);_(* \(#,##0\);_(* "-"_);_(@_)',
  42: r'_("$"* #,##0_);_("$"* \(#,##0\);_("$"* "-"_);_(@_)',
  43: r'_(* #,##0.00_);_(* \(#,##0.00\);_(* "-"??_);_(@_)',
  44: r'_("$"* #,##0.00_);_("$"* \(#,##0.00\);_("$"* "-"??_);_(@_)',
  50: 'm/d/yy',
  51: 'm/d/yy',
  52: 'm/d/yy',
  53: 'm/d/yy',
  54: 'm/d/yy',
  55: 'm/d/yy',
  56: 'm/d/yy',
  57: 'm/d/yy',
  58: 'm/d/yy',
  59: '0',
  60: '0.00',
  61: '#,##0',
  62: '#,##0.00',
  63: r'"$"#,##0_);\("$"#,##0\)',
  64: r'"$"#,##0_);[Red]\("$"#,##0\)',
  65: r'"$"#,##0.00_);\("$"#,##0.00\)',
  66: r'"$"#,##0.00_);[Red]\("$"#,##0.00\)',
  67: '0%',
  68: '0.00%',
  69: '# ?/?',
  70: '# ??/??',
  71: 'm/d/yy',
  72: 'm/d/yy',
  73: 'd-mmm-yy',
  74: 'd-mmm',
  75: 'mmm-yy',
  76: 'h:mm',
  77: 'h:mm:ss',
  78: 'm/d/yy h:mm',
  79: 'mm:ss',
  80: '[h]:mm:ss',
  81: 'mmss.0',
};

/// Reads an XLSX file from an already opened ZIP.
WorkBook parseXlsx(ZipArchive zip, ReadOptions opts) {
  // main part
  var wbPath = 'xl/workbook.xml';
  final root = _parseRels(zip, '');
  for (final r in root.values) {
    if (r.type == _relOfficeDoc || r.type == _relStrictOfficeDoc) wbPath = r.target;
  }
  final wbEntry = zip.find(wbPath) ?? zip.find('xl/workbook.bin');
  if (wbEntry == null) throw const FormatException('XLSX sem workbook.xml');
  if (wbEntry.name.endsWith('.bin')) {
    throw UnsupportedError('XLSB is not supported by this port');
  }
  final wbRels = _parseRels(zip, wbPath);

  final wb = WorkBook();
  final sheetTargets = <String?>[];
  // workbook.xml
  {
    final sc = XmlScanner(wbEntry.text);
    var dnFrom = -1;
    DefinedName? dn;
    while (sc.next()) {
      switch (sc.localName) {
        case 'sheet':
          if (!sc.opens) break;
          final name = sc.attr('name') ?? 'Sheet${wb.sheetNames.length + 1}';
          final state = sc.attr('state');
          wb.sheetNames.add(name);
          wb.workbook.sheets.add(SheetProps(hidden: state == 'veryHidden' ? 2 : (state == 'hidden' ? 1 : 0)));
          final rid = sc.attr('r:id') ?? sc.attrLocal('id');
          final rel = rid == null ? null : wbRels[rid];
          sheetTargets.add(rel != null && rel.type.endsWith('/worksheet') ? rel.target : null);
        case 'workbookPr':
          if (!sc.opens) break;
          wb.workbook.props.date1904 = parseXmlBool(sc.attr('date1904'));
          wb.workbook.props.codeName = sc.attr('codeName');
        case 'definedName':
          if (sc.isStart) {
            dnFrom = sc.tagEnd;
            final ls = int.tryParse(sc.attr('localSheetId') ?? '');
            dn = DefinedName(sc.attr('name') ?? '', '',
                sheet: ls, comment: sc.attr('comment'), hidden: parseXmlBool(sc.attr('hidden')));
          } else if (sc.isEnd && dn != null) {
            dn.ref = _unescapeOoxml(sc.textSince(dnFrom));
            wb.workbook.names.add(dn);
            dn = null;
          }
      }
    }
  }
  final date1904 = wb.workbook.props.date1904;

  final core = zip.find('docProps/core.xml');
  if (core != null) wb.props = parseCoreProps(core.text);
  final app = zip.find('docProps/app.xml');
  if (app != null) wb.props = parseExtProps(app.text, wb.props ?? DocumentProperties());
  wb.bookType = wbEntry.name.endsWith('.xlsm') || zip.find('xl/vbaProject.bin') != null ? 'xlsm' : 'xlsx';
  if (opts.bookSheets || opts.bookProps) return wb;

  // shared strings and styles
  var sst = const <String>[];
  var styles = XlsxStyles();
  for (final r in wbRels.values) {
    if (r.type.endsWith('/sharedStrings')) {
      final e = zip.find(r.target);
      if (e != null) sst = _parseSst(e.text);
    } else if (r.type.endsWith('/styles')) {
      final e = zip.find(r.target);
      if (e != null) styles = parseXlsxStyles(e.text, _unescapeOoxml, full: true);
    }
  }
  final table = SSF.getTable();
  String fmtOf(int id) => styles.numFmts[id] ?? table[id] ?? _implicit[id] ?? 'General';

  for (var i = 0; i < wb.sheetNames.length; i++) {
    final name = wb.sheetNames[i];
    if (!opts.wantsSheet(i, name)) continue;
    final path = sheetTargets[i];
    final entry = path == null ? null : zip.find(path);
    if (entry == null) {
      wb.sheets[name] = WorkSheet();
      continue;
    }
    final links = <_Link>[];
    final ws = _parseSheet(entry.text, sst, styles, fmtOf, opts, date1904, links);
    final rels = _parseRels(zip, path!);
    _applySheetRels(zip, ws, links, rels, opts.sheetRows);
    wb.sheets[name] = ws;
  }
  _applyPrintNames(wb);
  return wb;
}

final RegExp _areaRe = RegExp(r'!\$?([A-Za-z]{1,3})\$?(\d+):\$?([A-Za-z]{1,3})\$?(\d+)$');
final RegExp _titleRowsRe = RegExp(r'!\$?(\d+):\$?(\d+)(?=,|$)');
final RegExp _titleColsRe = RegExp(r'!\$?([A-Za-z]{1,3}):\$?([A-Za-z]{1,3})(?=,|$)');

/// `_xlnm.Print_Area` and `_xlnm.Print_Titles` → [WorkSheet.printArea],
/// [WorkSheet.printTitleRows] and [WorkSheet.printTitleCols]. The names stay
/// in the workbook (as in SheetJS).
void _applyPrintNames(WorkBook wb) {
  for (final n in wb.workbook.names) {
    final i = n.sheet;
    if (i == null || i < 0 || i >= wb.sheetNames.length) continue;
    final ws = wb.sheets[wb.sheetNames[i]];
    if (ws == null) continue;
    if (n.name == '_xlnm.Print_Area' && !n.ref.contains(',')) {
      final m = _areaRe.firstMatch(n.ref);
      if (m != null) {
        ws.printArea = CellRange.fromBounds(int.parse(m.group(2)!) - 1, decodeCol(m.group(1)!.toUpperCase()),
            int.parse(m.group(4)!) - 1, decodeCol(m.group(3)!.toUpperCase()));
      }
    } else if (n.name == '_xlnm.Print_Titles') {
      final r = _titleRowsRe.firstMatch(n.ref);
      if (r != null) ws.printTitleRows = (int.parse(r.group(1)!) - 1, int.parse(r.group(2)!) - 1);
      final c = _titleColsRe.firstMatch(n.ref);
      if (c != null) {
        ws.printTitleCols = (decodeCol(c.group(1)!.toUpperCase()), decodeCol(c.group(2)!.toUpperCase()));
      }
    }
  }
}

/// `<hyperlink>` of a sheet: ref, relationship id, location, tooltip.
typedef _Link = (String ref, String? rid, String? location, String? tooltip);

/// The `t` attribute of the current `<c>`, as one of the constant type
/// names when the raw value is one of them (no allocation), `'n'` when absent.
String _cellTypeAttr(XmlScanner sc) {
  final start = sc.attrStart('t');
  if (start < 0) return 'n';
  final src = sc.src;
  switch (sc.attrValueEnd - start) {
    case 1:
      switch (src.codeUnitAt(start)) {
        case 110:
          return 'n';
        case 115:
          return 's';
        case 98:
          return 'b';
        case 100:
          return 'd';
        case 101:
          return 'e';
      }
    case 3:
      if (src.startsWith('str', start)) return 'str';
    case 9:
      if (src.startsWith('inlineStr', start)) return 'inlineStr';
  }
  return sc.attr('t')!;
}

/// Moves [sc] to the closing `</sheetData>` (with any prefix), or to the end.
void _skipToSheetDataEnd(XmlScanner sc) {
  final s = sc.src;
  var k = s.indexOf('sheetData>', sc.tagEnd);
  while (k >= 0) {
    final lt = s.lastIndexOf('<', k);
    if (lt >= 0 && lt + 1 < s.length && s.codeUnitAt(lt + 1) == 47) {
      sc.position = lt;
      return;
    }
    k = s.indexOf('sheetData>', k + 1);
  }
  sc.position = s.length;
}

WorkSheet _parseSheet(String xml, List<String> sst, XlsxStyles styles, String Function(int) fmtOf,
    ReadOptions opts, bool date1904, List<_Link> links) {
  final ws = WorkSheet();
  final sc = XmlScanner(xml);
  CellRange? dim;
  var sr = 2000000, sc0 = 2000000, er = -1, ec = -1;
  var R = -1, C = -1;
  final sharedf = <String, (int, int, String)>{};
  final arrayf = <(CellRange, String)>[];
  final cols = <ColInfo?>[];
  final rows = <RowInfo?>[];
  final sheetRows = opts.sheetRows;
  // number format cache by xf index
  final xfFmtCache = <int, String>{};
  final xfIsDate = <int, bool>{};
  SheetView? view;
  PageSetup? page;
  var fitToPage = false;
  ConditionalFormat? cf;
  CfRule? rule;
  DataValidation? dv;
  var textFrom = -1;

  while (sc.next()) {
    // cells and rows are almost every tag: name them without a substring
    final local = sc.localIs('c')
        ? 'c'
        : sc.localIs('row')
            ? 'row'
            : sc.localName;
    switch (local) {
      case 'extLst':
        // extensions (x14 conditional formats, sparklines...) are skipped
        if (sc.isStart) {
          var depth = 1;
          while (depth > 0 && sc.next()) {
            if (sc.localIs('extLst')) {
              if (sc.isStart) depth++;
              if (sc.isEnd) depth--;
            }
          }
        }
      case 'tabColor':
        if (sc.opens) ws.tabColor = readXlsxColor(sc);
      case 'pageSetUpPr':
        if (sc.opens && parseXmlBool(sc.attr('fitToPage'))) fitToPage = true;
      case 'sheetView':
        if (!sc.opens || view != null) break;
        bool on(String a) => sc.attr(a) == null || parseXmlBool(sc.attr(a));
        final zoom = int.tryParse(sc.attr('zoomScale') ?? '');
        view = SheetView(
          showGridLines: on('showGridLines'),
          showHeaders: on('showRowColHeaders'),
          showZeros: on('showZeros'),
          rightToLeft: parseXmlBool(sc.attr('rightToLeft')),
          zoom: zoom == 100 ? null : zoom,
        );
      case 'pane':
        if (!sc.opens || view == null) break;
        final state = sc.attr('state');
        if (state == 'frozen' || state == 'frozenSplit') {
          view.frozenCols = double.tryParse(sc.attr('xSplit') ?? '')?.toInt() ?? 0;
          view.frozenRows = double.tryParse(sc.attr('ySplit') ?? '')?.toInt() ?? 0;
        }
      case 'selection':
        if (!sc.opens || view == null) break;
        final ac = sc.attr('activeCell');
        if (ac != null && ac != 'A1' && ac != encodeCellRC(view.frozenRows, view.frozenCols)) view.activeCell = ac;
      case 'sheetFormatPr':
        if (!sc.opens) break;
        ws.defaultColWidth = double.tryParse(sc.attr('defaultColWidth') ?? '');
        if (parseXmlBool(sc.attr('customHeight'))) {
          ws.defaultRowHeight = double.tryParse(sc.attr('defaultRowHeight') ?? '');
        }
      case 'sheetProtection':
        if (!sc.opens) break;
        // OOXML: "1" = the action is protected (not allowed)
        bool locked(String a, bool def) => sc.attr(a) == null ? def : parseXmlBool(sc.attr(a));
        if (!locked('sheet', false)) break;
        ws.protection = SheetProtection(
          passwordHash: sc.attr('password'),
          editObjects: !locked('objects', false),
          editScenarios: !locked('scenarios', false),
          selectLockedCells: !locked('selectLockedCells', false),
          selectUnlockedCells: !locked('selectUnlockedCells', false),
          formatCells: !locked('formatCells', true),
          formatColumns: !locked('formatColumns', true),
          formatRows: !locked('formatRows', true),
          insertColumns: !locked('insertColumns', true),
          insertRows: !locked('insertRows', true),
          insertHyperlinks: !locked('insertHyperlinks', true),
          deleteColumns: !locked('deleteColumns', true),
          deleteRows: !locked('deleteRows', true),
          sort: !locked('sort', true),
          autoFilter: !locked('autoFilter', true),
          pivotTables: !locked('pivotTables', true),
        );
      case 'conditionalFormatting':
        if (sc.isStart) {
          cf = ConditionalFormat(parseRanges(sc.attr('sqref') ?? ''), []);
        } else if (sc.isEnd) {
          if (cf != null && cf.rules.isNotEmpty && cf.ranges.isNotEmpty) ws.conditionalFormats.add(cf);
          cf = null;
        }
      case 'cfRule':
        if (sc.isEnd) {
          rule = null;
          break;
        }
        if (cf == null || !sc.opens) break;
        final dxf = int.tryParse(sc.attr('dxfId') ?? '');
        final r = CfRule(
          type: sc.attr('type') ?? 'expression',
          operator: CompareOperator.fromXml(sc.attr('operator')),
          text: sc.attr('text'),
          style: dxf != null && dxf >= 0 && dxf < styles.dxfs.length ? styles.dxfs[dxf] : null,
          rank: int.tryParse(sc.attr('rank') ?? ''),
          percent: parseXmlBool(sc.attr('percent')),
          bottom: parseXmlBool(sc.attr('bottom')),
          stopIfTrue: parseXmlBool(sc.attr('stopIfTrue')),
          priority: int.tryParse(sc.attr('priority') ?? ''),
        );
        cf.rules.add(r);
        rule = sc.isStart ? r : null;
      case 'formula':
        if (rule == null) break;
        if (sc.isStart) {
          textFrom = sc.tagEnd;
        } else if (sc.isEnd) {
          rule.formulas.add(_unescapeOoxml(sc.textSince(textFrom)));
        }
      case 'cfvo':
        if (rule != null && sc.opens) rule.cfvos.add(CfValue(sc.attr('type') ?? 'min', sc.attr('val')));
      case 'color':
        if (rule != null && sc.opens) {
          final c = readXlsxColor(sc);
          if (c != null) rule.colors.add(c);
        }
      case 'dataValidation':
        if (sc.isEnd) {
          dv = null;
          break;
        }
        if (!sc.opens) break;
        final d = DataValidation(
          ranges: parseRanges(sc.attr('sqref') ?? ''),
          type: ValidationType.fromXml(sc.attr('type')),
          operator: CompareOperator.fromXml(sc.attr('operator')),
          allowBlank: parseXmlBool(sc.attr('allowBlank')),
          showDropDown: !parseXmlBool(sc.attr('showDropDown')),
          showInputMessage: parseXmlBool(sc.attr('showInputMessage')),
          showErrorMessage: parseXmlBool(sc.attr('showErrorMessage')),
          errorStyle: switch (sc.attr('errorStyle')) {
            'warning' => ValidationErrorStyle.warning,
            'information' => ValidationErrorStyle.information,
            _ => ValidationErrorStyle.stop,
          },
          errorTitle: sc.attr('errorTitle'),
          error: sc.attr('error'),
          promptTitle: sc.attr('promptTitle'),
          prompt: sc.attr('prompt'),
        );
        if (d.ranges.isNotEmpty) ws.dataValidations.add(d);
        dv = sc.isStart ? d : null;
      case 'formula1' || 'formula2':
        if (dv == null) break;
        if (sc.isStart) {
          textFrom = sc.tagEnd;
        } else if (sc.isEnd) {
          final t = _unescapeOoxml(sc.textSince(textFrom));
          if (local == 'formula1') {
            dv.formula1 = t;
          } else {
            dv.formula2 = t;
          }
        }
      case 'printOptions':
        if (!sc.opens) break;
        (page ??= PageSetup())
          ..centerHorizontally = parseXmlBool(sc.attr('horizontalCentered'))
          ..centerVertically = parseXmlBool(sc.attr('verticalCentered'))
          ..printGridLines = parseXmlBool(sc.attr('gridLines'))
          ..printHeadings = parseXmlBool(sc.attr('headings'));
      case 'pageSetup':
        if (!sc.opens) break;
        final p = page ??= PageSetup();
        p.paperSize = int.tryParse(sc.attr('paperSize') ?? '');
        final scale = int.tryParse(sc.attr('scale') ?? '');
        p.scale = scale == 100 ? null : scale;
        p.orientation = switch (sc.attr('orientation')) {
          'landscape' => PageOrientation.landscape,
          'portrait' => PageOrientation.portrait,
          _ => null,
        };
        if (fitToPage) {
          p.fitToWidth = int.tryParse(sc.attr('fitToWidth') ?? '') ?? 1;
          p.fitToHeight = int.tryParse(sc.attr('fitToHeight') ?? '') ?? 1;
        }
      case 'oddHeader' || 'oddFooter':
        if (sc.isStart) {
          textFrom = sc.tagEnd;
        } else if (sc.isEnd) {
          final t = _unescapeOoxml(sc.textSince(textFrom));
          if (local == 'oddHeader') {
            (page ??= PageSetup()).header = t;
          } else {
            (page ??= PageSetup()).footer = t;
          }
        }
      case 'dimension':
        final ref = sc.attr('ref');
        // as in SheetJS, a single-cell dimension (the `ref="A1"` that some
        // libraries always write) is ignored: the range comes from the cells
        if (ref != null && ref.contains(':')) {
          final d = decodeRange(ref);
          if (d.s.r >= 0 && d.s.c >= 0 && d.e.r >= d.s.r && d.e.c >= d.s.c) dim = d;
        }
      case 'col':
        if (!sc.opens) break;
        final min = int.tryParse(sc.attr('min') ?? '') ?? 1;
        final max = int.tryParse(sc.attr('max') ?? '') ?? min;
        final width = double.tryParse(sc.attr('width') ?? '');
        final hidden = parseXmlBool(sc.attr('hidden'));
        final level = int.tryParse(sc.attr('outlineLevel') ?? '');
        if (width == null && !hidden && level == null) break;
        if (max - min > 16384) break;
        for (var c = min - 1; c < max; c++) {
          while (cols.length <= c) {
            cols.add(null);
          }
          cols[c] = ColInfo(
              width: width,
              wpx: width == null ? null : ((width + (128 / 6).round() / 256) * 6).floorToDouble(),
              hidden: hidden,
              level: level);
        }
      case 'row':
        if (sc.isEnd) break;
        final r = int.tryParse(sc.attr('r') ?? '');
        R = r != null ? r - 1 : R + 1;
        C = -1;
        if (sheetRows > 0 && R >= sheetRows) {
          // the rest of the rows is not read, but what follows them is
          // (merges, hyperlinks, autofilter...), as in SheetJS
          _skipToSheetDataEnd(sc);
          break;
        }
        final ht = double.tryParse(sc.attr('ht') ?? '');
        final hidden = parseXmlBool(sc.attr('hidden'));
        final level = int.tryParse(sc.attr('outlineLevel') ?? '');
        if ((ht != null && parseXmlBool(sc.attr('customHeight'))) || hidden || (level != null && level > 0)) {
          while (rows.length <= R) {
            rows.add(null);
          }
          rows[R] = RowInfo(hpt: ht, hpx: ht == null ? null : ht * 96 / 72, hidden: hidden, level: level);
        }
      case 'c':
        if (sc.isEnd) break;
        final src = sc.src;
        final rs = sc.attrStart('r');
        if (rs >= 0) {
          // decodeCell over the raw value, without a substring
          final re = sc.attrValueEnd;
          var col = 0, row = 0, i = rs;
          var hasCol = false, hasRow = false, entity = false;
          for (; i < re; i++) {
            final ch = src.codeUnitAt(i);
            if (ch == 36) continue;
            final u = ch >= 97 && ch <= 122 ? ch - 32 : ch;
            if (u < 65 || u > 90) break;
            col = 26 * col + u - 64;
            hasCol = true;
          }
          for (; i < re; i++) {
            final ch = src.codeUnitAt(i);
            if (ch == 36) continue;
            if (ch < 48 || ch > 57) {
              entity = ch == 38;
              break;
            }
            row = 10 * row + ch - 48;
            hasRow = true;
          }
          if (entity) {
            final a = decodeCell(sc.attr('r')!);
            if (a.r >= 0) R = a.r;
            C = a.c;
          } else {
            if (hasRow) R = row - 1;
            C = hasCol ? col - 1 : -1;
          }
        } else {
          C++;
        }
        final t = _cellTypeAttr(sc);
        var s = 0;
        final ss = sc.attrStart('s');
        if (ss >= 0) {
          final se = sc.attrValueEnd;
          var i = ss;
          for (; i < se; i++) {
            final ch = src.codeUnitAt(i);
            if (ch < 48 || ch > 57) break;
            s = s * 10 + ch - 48;
          }
          if (i < se || se == ss) s = int.tryParse(sc.attr('s')!) ?? 0;
        }
        String? v, f, ftype, fref, fsi;
        String? inline;
        if (sc.isStart) {
          var vFrom = -1, fFrom = -1;
          while (sc.next()) {
            if (sc.localIs('v')) {
              if (sc.isStart) {
                vFrom = sc.tagEnd;
              } else if (sc.isEnd) {
                v = sc.textSince(vFrom);
              }
            } else if (sc.localIs('f')) {
              if (sc.opens) {
                ftype = sc.attr('t');
                fref = sc.attr('ref');
                fsi = sc.attr('si');
              }
              if (sc.isStart) {
                fFrom = sc.tagEnd;
              } else if (sc.isEnd) {
                f = _unescapeOoxml(sc.textSince(fFrom));
              }
            } else if (sc.localIs('is')) {
              if (sc.isStart) {
                inline = _readRichText(sc, 'is');
              } else if (sc.isEmpty) {
                inline = '';
              }
            } else if (sc.isEnd && sc.localIs('c')) {
              break;
            }
          }
        }
        // cell
        final cell = Cell(CellType.n);
        var keep = true;
        switch (t) {
          case 'n':
            if (v == null || v.isEmpty) {
              if (!opts.sheetStubs) keep = f != null || ftype != null;
              cell.t = CellType.z;
            } else {
              cell.v = _num(v);
            }
          case 's':
            if (v == null) {
              keep = opts.sheetStubs;
              cell.t = CellType.z;
            } else {
              cell.t = CellType.s;
              final idx = int.tryParse(v) ?? -1;
              cell.v = idx >= 0 && idx < sst.length ? sst[idx] : '';
            }
          case 'str':
            cell.t = CellType.s;
            cell.v = _unescapeOoxml(v ?? '');
          case 'inlineStr':
            cell.t = CellType.s;
            cell.v = inline ?? '';
          case 'b':
            cell.t = CellType.b;
            cell.v = parseXmlBool(v);
          case 'd':
            final d = parseIsoDate(v ?? '');
            if (d == null) {
              cell.t = CellType.s;
              cell.v = v ?? '';
            } else if (opts.cellDates) {
              cell.t = CellType.d;
              cell.v = d;
            } else {
              cell.v = _clean(datenum(d, date1904: date1904));
            }
          case 'e':
            cell.t = CellType.e;
            if (opts.cellText) cell.w = v;
            cell.v = errorValues[v] ?? 0x0F;
          default:
            cell.v = _num(v ?? '');
        }
        // formulas
        if (opts.cellFormula) {
          if (ftype == 'shared' && fsi != null) {
            if (f != null && f.isNotEmpty) {
              sharedf[fsi] = (R, C, f);
              cell.f = f;
            } else {
              final base = sharedf[fsi];
              if (base != null) cell.f = shiftFormula(base.$3, R - base.$1, C - base.$2);
            }
          } else if (ftype == 'array' && fref != null) {
            cell.F = fref;
            if (f != null) cell.f = f;
            arrayf.add((decodeRange(fref), fref));
          } else if (f != null && f.isNotEmpty) {
            cell.f = f;
          }
          if (cell.f == null && arrayf.isNotEmpty) {
            for (final (rng, ref) in arrayf) {
              if (rng.contains(R, C)) cell.F = ref;
            }
          }
          if (cell.f != null || cell.F != null) keep = true;
        }
        if (!keep) break;
        // number format and text
        final fmtId = s < styles.xfNumFmt.length ? styles.xfNumFmt[s] : 0;
        final fmt = xfFmtCache[s] ??= fmtOf(fmtId);
        if (opts.cellNF) cell.z = fmt;
        if (opts.cellStyles && s != 0) cell.s = styles.styleOf(s, fmtOf);
        if (opts.cellDates && cell.t == CellType.n && cell.v is num && (xfIsDate[s] ??= SSF.isDate(fmt))) {
          cell.v = numdate((cell.v as num) + (date1904 ? 1462 : 0));
          cell.t = CellType.d;
        }
        if (opts.cellText && cell.t != CellType.z && cell.t != CellType.e) {
          try {
            if (cell.t == CellType.d) {
              final dn = datenum(cell.v as DateTime, date1904: date1904);
              cell.w = fmtId == 0 ? SSF.general(_clean(dn)) : SSF.format(fmt, dn, date1904: date1904);
            } else if (fmtId == 0 && fmt == 'General') {
              cell.w = SSF.general(cell.v);
            } else {
              cell.w = SSF.format(fmt, cell.v, date1904: date1904);
            }
          } catch (_) {
            if (opts.wtf) rethrow;
          }
        }
        if (cell.t == CellType.z && !opts.sheetStubs && cell.f == null && cell.F == null) break;
        final data = ws.data;
        while (data.length <= R) {
          data.add(null);
        }
        final row = data[R] ??= <Cell?>[];
        if (row.length == C) {
          row.add(cell);
        } else {
          if (row.length < C) row.length = C + 1;
          row[C] = cell;
        }
        if (R < sr) sr = R;
        if (R > er) er = R;
        if (C < sc0) sc0 = C;
        if (C > ec) ec = C;
      case 'hyperlink':
        if (!sc.opens) break;
        final ref = sc.attr('ref');
        if (ref == null) break;
        links.add((ref, sc.attr('r:id') ?? sc.attrLocal('id'), sc.attr('location'), sc.attr('tooltip')));
      case 'mergeCell':
        final ref = sc.attr('ref');
        if (ref != null) ws.merges.add(decodeRange(ref));
      case 'autoFilter':
        final ref = sc.attr('ref');
        if (ref != null && sc.opens) ws.autofilter = decodeRange(ref);
      case 'pageMargins':
        if (!sc.opens) break;
        final m = <String, double>{};
        for (final k in const ['left', 'right', 'top', 'bottom', 'header', 'footer']) {
          final v = double.tryParse(sc.attr(k) ?? '');
          if (v != null) m[k] = v;
        }
        ws.margins = m;
    }
  }
  if (cols.isNotEmpty) ws.cols = cols;
  if (rows.isNotEmpty) ws.rows = rows;
  if (view != null && !view.isDefault) ws.view = view;
  if (page != null) ws.pageSetup = page;
  CellRange? ref = dim;
  if (er >= 0) {
    if (ref == null) {
      ref = CellRange.fromBounds(sr, sc0, er, ec);
    } else {
      if (sr < ref.s.r) ref.s.r = sr;
      if (sc0 < ref.s.c) ref.s.c = sc0;
      if (er > ref.e.r) ref.e.r = er;
      if (ec > ref.e.c) ref.e.c = ec;
    }
  }
  if (sheetRows > 0 && ref != null && ref.e.r >= sheetRows) {
    // as in SheetJS parse_ws_xml: cut at sheetRows, then at what was read
    ws.fullref = ref.copy();
    final readRow = er < 0 ? 0 : er, readCol = ec < 0 ? 0 : ec;
    ref.e.r = sheetRows - 1;
    if (ref.e.r > readRow) ref.e.r = readRow;
    if (ref.e.r < ref.s.r) ref.s.r = ref.e.r;
    if (ref.e.c > readCol) ref.e.c = readCol;
    if (ref.e.c < ref.s.c) ref.s.c = ref.e.c;
  }
  ws.ref = ref;
  return ws;
}

void _applySheetRels(ZipArchive zip, WorkSheet ws, List<_Link> links, Map<String, _Rel> rels, int sheetRows) {
  for (final rel in rels.values) {
    if (rel.external) continue;
    if (rel.type.endsWith('/drawing')) {
      _readDrawing(zip, ws, rel.target);
    } else if (rel.type.endsWith('/table')) {
      _readTable(zip, ws, rel.target);
    }
  }
  // hyperlinks (collected while reading the sheet). As in SheetJS, a stub
  // cell made only to hold a link does not widen the sheet's range.
  for (final (ref, rid, location, tooltip) in links) {
    String? target;
    if (rid != null && rels[rid] != null) {
      target = rels[rid]!.target;
      if (location != null) target = '$target#$location';
    } else if (location != null) {
      target = '#$location';
    }
    if (target == null) continue;
    final link = Hyperlink(target, tooltip: tooltip);
    final rng = decodeRange(ref);
    for (var r = rng.s.r; r <= rng.e.r; r++) {
      for (var c = rng.s.c; c <= rng.e.c; c++) {
        var cell = ws.cellAt(r, c);
        if (cell == null) {
          cell = Cell(CellType.z);
          ws.setCellAt(r, c, cell, expandRef: false);
        }
        cell.l = link;
      }
    }
  }
  // comments
  for (final rel in rels.values) {
    if (!rel.type.endsWith('/comments')) continue;
    final e = zip.find(rel.target);
    if (e == null) continue;
    final sc = XmlScanner(e.text);
    final authors = <String>[];
    var aFrom = -1;
    while (sc.next()) {
      if (sc.localIs('author')) {
        if (sc.isStart) aFrom = sc.tagEnd;
        if (sc.isEnd) authors.add(sc.textSince(aFrom));
      } else if (sc.localIs('comment') && sc.isStart) {
        final ref = sc.attr('ref');
        final aid = int.tryParse(sc.attr('authorId') ?? '') ?? -1;
        String text = '';
        while (sc.next()) {
          if (sc.localIs('text') && sc.isStart) {
            text = _readRichText(sc, 'text');
          } else if (sc.isEnd && sc.localIs('comment')) {
            break;
          }
        }
        if (ref == null) continue;
        final a = decodeCell(ref);
        if (sheetRows > 0 && a.r >= sheetRows) continue; // as in SheetJS
        var cell = ws.cellAt(a.r, a.c);
        if (cell == null) {
          cell = Cell(CellType.z);
          ws.setCellAt(a.r, a.c, cell);
        }
        (cell.c ??= []).add(CellComment(text, a: aid >= 0 && aid < authors.length ? authors[aid] : null));
      }
    }
  }
}

/// Images (`xdr:pic`) of a drawing part. Charts and shapes are not read.
void _readDrawing(ZipArchive zip, WorkSheet ws, String path) {
  final e = zip.find(path);
  if (e == null) return;
  final rels = _parseRels(zip, path);
  final sc = XmlScanner(e.text);
  const emu = 9525;
  var col = 0, row = 0, colOff = 0, rowOff = 0;
  int? cx, cy;
  String? embed, descr;
  var inFrom = false, isPic = false;
  var vFrom = -1;
  while (sc.next()) {
    final local = sc.localName;
    switch (local) {
      case 'oneCellAnchor' || 'twoCellAnchor' || 'absoluteAnchor':
        if (sc.isStart) {
          col = row = colOff = rowOff = 0;
          cx = cy = null;
          embed = descr = null;
          isPic = false;
        } else if (sc.isEnd && isPic && embed != null) {
          final rel = rels[embed];
          final media = rel == null || rel.external ? null : zip.find(rel.target);
          if (media == null) break;
          final bytes = media.content;
          try {
            imageExtension(bytes);
          } catch (_) {
            break; // EMF, WMF, SVG...
          }
          ws.images.add(SheetImage(bytes,
              row: row,
              col: col,
              offsetX: colOff ~/ emu,
              offsetY: rowOff ~/ emu,
              width: cx == null ? null : cx ~/ emu,
              height: cy == null ? null : cy ~/ emu,
              description: descr));
        }
      case 'from':
        if (sc.isStart) inFrom = true;
        if (sc.isEnd) inFrom = false;
      case 'col' || 'row' || 'colOff' || 'rowOff':
        if (!inFrom) break;
        if (sc.isStart) {
          vFrom = sc.tagEnd;
        } else if (sc.isEnd) {
          final v = int.tryParse(sc.textSince(vFrom).trim()) ?? 0;
          switch (local) {
            case 'col':
              col = v;
            case 'row':
              row = v;
            case 'colOff':
              colOff = v;
            default:
              rowOff = v;
          }
        }
      case 'ext':
        if (sc.opens && cx == null) {
          cx = int.tryParse(sc.attr('cx') ?? '');
          cy = int.tryParse(sc.attr('cy') ?? '');
        }
      case 'pic':
        if (sc.isStart) isPic = true;
      case 'cNvPr':
        if (sc.opens && isPic) descr = sc.attr('descr');
      case 'blip':
        if (sc.opens) embed = sc.attr('r:embed') ?? sc.attrLocal('embed');
    }
  }
}

/// Excel table (`xl/tables/tableN.xml`).
void _readTable(ZipArchive zip, WorkSheet ws, String path) {
  final e = zip.find(path);
  if (e == null) return;
  final sc = XmlScanner(e.text);
  SheetTable? t;
  var filter = false;
  while (sc.next()) {
    if (!sc.opens) continue;
    switch (sc.localName) {
      case 'table':
        final ref = sc.attr('ref');
        if (ref == null) return;
        t = SheetTable(decodeRange(ref), name: sc.attr('displayName') ?? sc.attr('name'));
      case 'autoFilter':
        filter = true;
      case 'tableStyleInfo':
        if (t == null) break;
        t
          ..style = sc.attr('name') ?? t.style
          ..showFirstColumn = parseXmlBool(sc.attr('showFirstColumn'))
          ..showLastColumn = parseXmlBool(sc.attr('showLastColumn'))
          ..showRowStripes = parseXmlBool(sc.attr('showRowStripes'))
          ..showColumnStripes = parseXmlBool(sc.attr('showColumnStripes'));
    }
  }
  if (t == null) return;
  t.showFilterButton = filter;
  ws.tables.add(t);
}

num _num(String s) {
  final i = int.tryParse(s);
  if (i != null) return i;
  return double.tryParse(s) ?? double.nan;
}

num _clean(num v) {
  if (v is double && v == v.truncateToDouble() && v.abs() < 9007199254740992) return v.toInt();
  return v;
}
