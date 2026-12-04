/// Reading of XLSX/XLSM (Office Open XML), ported from SheetJS
/// `bits/67_wsxml.js`, `72_wbxml.js`, `42_sstxml.js`, `47_styxml.js`,
/// `57_cmntxml.js` and `85_parsezip.js`.
library;

import '../model/address.dart';
import '../model/cell.dart';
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
  final b = StringBuffer();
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
            b.write(only);
            single = false;
          }
          b.write(t);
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
  return _unescapeOoxml(single ? (only ?? '') : b.toString());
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

class _Styles {
  final Map<int, String> numFmts = {};
  final List<int> xfNumFmt = [];
}

_Styles _parseStyles(String xml) {
  final st = _Styles();
  final sc = XmlScanner(xml);
  var inCellXfs = false;
  while (sc.next()) {
    switch (sc.localName) {
      case 'numFmt':
        if (!sc.opens) break;
        final id = int.tryParse(sc.attr('numFmtId') ?? '');
        final code = sc.attr('formatCode');
        if (id != null && code != null) st.numFmts[id] = _unescapeOoxml(code);
      case 'cellXfs':
        if (sc.isStart) inCellXfs = true;
        if (sc.isEnd) inCellXfs = false;
      case 'xf':
        if (inCellXfs && sc.opens) st.xfNumFmt.add(int.tryParse(sc.attr('numFmtId') ?? '0') ?? 0);
    }
  }
  return st;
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
  // parte principal
  var wbPath = 'xl/workbook.xml';
  final root = _parseRels(zip, '');
  for (final r in root.values) {
    if (r.type == _relOfficeDoc || r.type == _relStrictOfficeDoc) wbPath = r.target;
  }
  final wbEntry = zip.find(wbPath) ?? zip.find('xl/workbook.bin');
  if (wbEntry == null) throw const FormatException('XLSX sem workbook.xml');
  if (wbEntry.name.endsWith('.bin')) {
    throw UnsupportedError('XLSB não é suportado por este port');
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

  // textos compartilhados e estilos
  var sst = const <String>[];
  var styles = _Styles();
  for (final r in wbRels.values) {
    if (r.type.endsWith('/sharedStrings')) {
      final e = zip.find(r.target);
      if (e != null) sst = _parseSst(e.text);
    } else if (r.type.endsWith('/styles')) {
      final e = zip.find(r.target);
      if (e != null) styles = _parseStyles(e.text);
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
    final ws = _parseSheet(entry.text, sst, styles, fmtOf, opts, date1904);
    final rels = _parseRels(zip, path!);
    _applySheetRels(zip, ws, entry.text, rels);
    wb.sheets[name] = ws;
  }
  return wb;
}

WorkSheet _parseSheet(String xml, List<String> sst, _Styles styles, String Function(int) fmtOf,
    ReadOptions opts, bool date1904) {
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
  var stop = false;
  // cache de formato por índice de xf
  final xfFmtCache = <int, String>{};
  final xfIsDate = <int, bool>{};

  while (!stop && sc.next()) {
    switch (sc.localName) {
      case 'dimension':
        final ref = sc.attr('ref');
        if (ref != null) {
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
          stop = true;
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
        final ref = sc.attr('r');
        if (ref != null) {
          final a = decodeCell(ref);
          if (a.r >= 0) R = a.r;
          C = a.c;
        } else {
          C++;
        }
        final t = sc.attr('t') ?? 'n';
        final s = int.tryParse(sc.attr('s') ?? '') ?? 0;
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
        // célula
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
        // fórmulas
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
        // formato e texto
        final fmtId = s < styles.xfNumFmt.length ? styles.xfNumFmt[s] : 0;
        final fmt = xfFmtCache[s] ??= fmtOf(fmtId);
        if (opts.cellNF) cell.z = fmt;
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
        if (row.length <= C) row.length = C + 1;
        row[C] = cell;
        if (R < sr) sr = R;
        if (R > er) er = R;
        if (C < sc0) sc0 = C;
        if (C > ec) ec = C;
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
    ws.fullref = ref.copy();
    ref.e.r = sheetRows - 1;
  }
  ws.ref = ref;
  return ws;
}

void _applySheetRels(ZipArchive zip, WorkSheet ws, String xml, Map<String, _Rel> rels) {
  // hiperlinks
  if (xml.contains('hyperlink')) {
    final sc = XmlScanner(xml);
    while (sc.next()) {
      if (!sc.opens || !sc.localIs('hyperlink')) continue;
      final ref = sc.attr('ref');
      if (ref == null) continue;
      final rid = sc.attr('r:id') ?? sc.attrLocal('id');
      String? target;
      if (rid != null && rels[rid] != null) {
        target = rels[rid]!.target;
        final loc = sc.attr('location');
        if (loc != null) target = '$target#$loc';
      } else {
        final loc = sc.attr('location');
        if (loc != null) target = '#$loc';
      }
      if (target == null) continue;
      final link = Hyperlink(target, tooltip: sc.attr('tooltip'));
      final rng = decodeRange(ref);
      for (var r = rng.s.r; r <= rng.e.r; r++) {
        for (var c = rng.s.c; c <= rng.e.c; c++) {
          var cell = ws.cellAt(r, c);
          if (cell == null) {
            cell = Cell(CellType.z);
            ws.setCellAt(r, c, cell);
          }
          cell.l = link;
        }
      }
    }
  }
  // comentários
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

num _num(String s) {
  final i = int.tryParse(s);
  if (i != null) return i;
  return double.tryParse(s) ?? double.nan;
}

num _clean(num v) {
  if (v is double && v == v.truncateToDouble() && v.abs() < 9007199254740992) return v.toInt();
  return v;
}
