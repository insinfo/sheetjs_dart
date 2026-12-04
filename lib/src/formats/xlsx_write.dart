/// Writing of XLSX, ported from SheetJS `bits/67_wsxml.js` (writing),
/// `72_wbxml.js`, `47_styxml.js`, `57_cmntxml.js`, `55_vml.js` and `86_writezip.js`.
library;

import 'dart:typed_data';

import '../model/address.dart';
import '../model/cell.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';
import '../utils/utils.dart' show jsNumberToString;
import '../xml/escape.dart';
import '../zip/zip.dart';
import 'props.dart';

const String _xmlHeader = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const String _nsMain = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const String _nsR = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const String _relBase = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// Text for OOXML XML: escapes entities and encodes control characters as
/// `_xHHHH_` (as well as a literal `_x` itself).
String _escapeOoxml(String s) {
  var needs = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c < 32 && c != 9 && c != 10 && c != 13) {
      needs = true;
      break;
    }
  }
  if (needs || s.contains('_x')) {
    s = s.replaceAllMapped(RegExp(r'_x([0-9A-Fa-f]{4})_'), (m) => '_x005F_x${m.group(1)}_');
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < 32 && c != 9 && c != 10 && c != 13) {
        b.write('_x${c.toRadixString(16).toUpperCase().padLeft(4, '0')}_');
      } else {
        b.writeCharCode(c);
      }
    }
    s = b.toString();
  }
  return escapeXmlText(s);
}

bool _needsSpacePreserve(String s) =>
    s.isNotEmpty &&
    (s.codeUnitAt(0) <= 32 || s.codeUnitAt(s.length - 1) <= 32 || s.contains('\n') || s.contains('  '));

class _XlsxWriter {
  final WorkBook wb;
  final WriteOptions opts;

  final Map<String, int> sstIndex = {};
  final List<String> sst = [];
  var sstCount = 0;

  /// Format → numFmtId; ids < 164 belong to the default table.
  final Map<String, int> numFmtIds = {};
  final Map<int, String> customFmts = {};

  /// numFmtId → index of the xf in cellXfs.
  final Map<int, int> xfByFmt = {0: 0};
  final List<int> xfFmts = [0];

  _XlsxWriter(this.wb, this.opts) {
    final table = SSF.getTable();
    for (final e in table.entries) {
      numFmtIds.putIfAbsent(e.value, () => e.key);
    }
  }

  int _xfFor(String? z, CellType t) {
    var fmt = z;
    if (fmt == null && t == CellType.d) fmt = SSF.getTable()[14] ?? 'm/d/yy';
    if (fmt == null || fmt == 'General') return 0;
    var id = numFmtIds[fmt];
    if (id == null) {
      id = 164 + customFmts.length;
      numFmtIds[fmt] = id;
      customFmts[id] = fmt;
    }
    var xf = xfByFmt[id];
    if (xf == null) {
      xf = xfFmts.length;
      xfFmts.add(id);
      xfByFmt[id] = xf;
    }
    return xf;
  }

  int _sst(String s) {
    sstCount++;
    var i = sstIndex[s];
    if (i == null) {
      i = sst.length;
      sst.add(s);
      sstIndex[s] = i;
    }
    return i;
  }

  Uint8List write() {
    if (wb.sheetNames.isEmpty) throw StateError('A pasta não tem planilhas');
    final z = ZipWriter();
    final level = opts.compressionLevel;
    final compress = opts.compression;
    void add(String name, String content) => z.addString(name, content, compress: compress, level: level);

    final sheetXml = <String>[];
    final sheetRels = <String?>[];
    final comments = <String?>[];
    final vmls = <String?>[];
    for (var i = 0; i < wb.sheetNames.length; i++) {
      final ws = wb.sheets[wb.sheetNames[i]] ?? WorkSheet();
      final res = _writeSheet(ws, i);
      sheetXml.add(res.$1);
      sheetRels.add(res.$2);
      comments.add(res.$3);
      vmls.add(res.$4);
    }

    final ct = StringBuffer('$_xmlHeader<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
    for (var i = 0; i < wb.sheetNames.length; i++) {
      ct.write('<Override PartName="/xl/worksheets/sheet${i + 1}.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
      if (comments[i] != null) {
        ct.write('<Override PartName="/xl/comments${i + 1}.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml"/>');
      }
    }
    ct.write('<Override PartName="/xl/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>');
    if (sst.isNotEmpty) {
      ct.write('<Override PartName="/xl/sharedStrings.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>');
    }
    ct.write('<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
        '</Types>');
    add('[Content_Types].xml', ct.toString());
    add('_rels/.rels', '$_xmlHeader<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="$_relBase/officeDocument" Target="xl/workbook.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
        '<Relationship Id="rId3" Type="$_relBase/extended-properties" Target="docProps/app.xml"/>'
        '</Relationships>');
    add('docProps/core.xml', writeCoreProps(wb.props));
    add('docProps/app.xml', writeExtProps(wb));
    add('xl/workbook.xml', _workbookXml());
    final wbr = StringBuffer('$_xmlHeader<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
    for (var i = 0; i < wb.sheetNames.length; i++) {
      wbr.write('<Relationship Id="rId${i + 1}" Type="$_relBase/worksheet" Target="worksheets/sheet${i + 1}.xml"/>');
    }
    var rid = wb.sheetNames.length;
    wbr.write('<Relationship Id="rId${++rid}" Type="$_relBase/theme" Target="theme/theme1.xml"/>');
    wbr.write('<Relationship Id="rId${++rid}" Type="$_relBase/styles" Target="styles.xml"/>');
    if (sst.isNotEmpty) wbr.write('<Relationship Id="rId${++rid}" Type="$_relBase/sharedStrings" Target="sharedStrings.xml"/>');
    wbr.write('</Relationships>');
    add('xl/_rels/workbook.xml.rels', wbr.toString());
    for (var i = 0; i < wb.sheetNames.length; i++) {
      add('xl/worksheets/sheet${i + 1}.xml', sheetXml[i]);
      if (sheetRels[i] != null) add('xl/worksheets/_rels/sheet${i + 1}.xml.rels', sheetRels[i]!);
      if (comments[i] != null) add('xl/comments${i + 1}.xml', comments[i]!);
      if (vmls[i] != null) add('xl/drawings/vmlDrawing${i + 1}.vml', vmls[i]!);
    }
    add('xl/theme/theme1.xml', _themeXml);
    add('xl/styles.xml', _stylesXml());
    if (sst.isNotEmpty) add('xl/sharedStrings.xml', _sstXml());
    return z.finish();
  }

  String _workbookXml() {
    final b = StringBuffer('$_xmlHeader<workbook xmlns="$_nsMain" xmlns:r="$_nsR">');
    b.write('<workbookPr');
    if (wb.workbook.props.date1904) b.write(' date1904="1"');
    if (wb.workbook.props.codeName != null) b.write(' codeName="${escapeXmlAttr(wb.workbook.props.codeName!)}"');
    b.write('/>');
    var active = 0;
    for (var i = 0; i < wb.sheetNames.length; i++) {
      if (i < wb.workbook.sheets.length && wb.workbook.sheets[i].hidden != 0) continue;
      active = i;
      break;
    }
    b.write('<bookViews><workbookView${active > 0 ? ' firstSheet="$active" activeTab="$active"' : ''}/></bookViews>');
    b.write('<sheets>');
    for (var i = 0; i < wb.sheetNames.length; i++) {
      b.write('<sheet name="${escapeXmlAttr(wb.sheetNames[i])}" sheetId="${i + 1}"');
      final hidden = i < wb.workbook.sheets.length ? wb.workbook.sheets[i].hidden : 0;
      if (hidden == 1) b.write(' state="hidden"');
      if (hidden == 2) b.write(' state="veryHidden"');
      b.write(' r:id="rId${i + 1}"/>');
    }
    b.write('</sheets>');
    final names = <DefinedName>[...wb.workbook.names];
    for (var i = 0; i < wb.sheetNames.length; i++) {
      final ws = wb.sheets[wb.sheetNames[i]];
      final af = ws?.autofilter;
      if (af == null) continue;
      if (names.any((n) => n.name == '_xlnm._FilterDatabase' && n.sheet == i)) continue;
      names.add(DefinedName('_xlnm._FilterDatabase', '${_quoteSheet(wb.sheetNames[i])}!${_absRange(af)}',
          sheet: i, hidden: true));
    }
    if (names.isNotEmpty) {
      b.write('<definedNames>');
      for (final n in names) {
        b.write('<definedName name="${escapeXmlAttr(n.name)}"');
        if (n.sheet != null) b.write(' localSheetId="${n.sheet}"');
        if (n.hidden) b.write(' hidden="1"');
        if (n.comment != null) b.write(' comment="${escapeXmlAttr(n.comment!)}"');
        b.write('>${_escapeOoxml(n.ref.startsWith('=') ? n.ref.substring(1) : n.ref)}</definedName>');
      }
      b.write('</definedNames>');
    }
    b.write('<calcPr calcId="0" fullCalcOnLoad="1"/></workbook>');
    return b.toString();
  }

  static String _absRange(CellRange r) =>
      '\$${encodeCol(r.s.c)}\$${r.s.r + 1}:\$${encodeCol(r.e.c)}\$${r.e.r + 1}';

  static String _quoteSheet(String s) =>
      RegExp(r'^[A-Za-z_][\w.]*$').hasMatch(s) ? s : "'${s.replaceAll("'", "''")}'";

  (String, String?, String?, String?) _writeSheet(WorkSheet ws, int idx) {
    final b = StringBuffer('$_xmlHeader<worksheet xmlns="$_nsMain" xmlns:r="$_nsR">');
    final ref = ws.ref;
    b.write('<dimension ref="${ref == null ? 'A1' : encodeRange(ref)}"/>');
    b.write('<sheetViews><sheetView workbookViewId="0"${idx == 0 ? ' tabSelected="1"' : ''}/></sheetViews>');
    b.write('<sheetFormatPr defaultRowHeight="15"/>');
    final cols = ws.cols;
    if (cols != null && cols.any((c) => c != null)) {
      b.write('<cols>');
      for (var c = 0; c < cols.length; c++) {
        final col = cols[c];
        if (col == null) continue;
        final width = col.width ?? (col.wch != null ? col.wch! + 0.71 : (col.wpx != null ? (col.wpx! - 5) / 7 + 0.71 : null));
        b.write('<col min="${c + 1}" max="${c + 1}" width="${width == null ? 9.140625 : _fmtNum(width)}"');
        if (width != null) b.write(' customWidth="1"');
        if (col.hidden) b.write(' hidden="1"');
        if (col.level != null && col.level! > 0) b.write(' outlineLevel="${col.level}"');
        b.write('/>');
      }
      b.write('</cols>');
    }
    b.write('<sheetData>');
    final rels = <String>[];
    final hyperlinks = StringBuffer();
    final commentCells = <(int, int, Cell)>[];
    final rows = ws.rows;
    final date1904 = wb.workbook.props.date1904;
    if (ref != null) {
      final lastRow = ws.data.length - 1 < ref.e.r ? ws.data.length - 1 : ref.e.r;
      for (var r = ref.s.r; r <= (rows != null && rows.length - 1 > lastRow ? rows.length - 1 : lastRow); r++) {
        final data = r < ws.data.length ? ws.data[r] : null;
        final ri = rows != null && r < rows.length ? rows[r] : null;
        final hasCells = data != null && data.any((c) => c != null);
        if (!hasCells && ri == null) continue;
        b.write('<row r="${r + 1}"');
        if (ri != null) {
          final hpt = ri.hpt ?? (ri.hpx != null ? ri.hpx! * 72 / 96 : null);
          if (hpt != null) b.write(' ht="${_fmtNum(hpt)}" customHeight="1"');
          if (ri.hidden) b.write(' hidden="1"');
          if (ri.level != null && ri.level! > 0) b.write(' outlineLevel="${ri.level}"');
        }
        if (!hasCells) {
          b.write('/>');
          continue;
        }
        b.write('>');
        for (var c = 0; c < data.length; c++) {
          final cell = data[c];
          if (cell == null) continue;
          if (cell.c != null && cell.c!.isNotEmpty) commentCells.add((r, c, cell));
          final target = cell.l?.target;
          if (target != null) {
            final a1 = encodeCellRC(r, c);
            if (target.startsWith('#')) {
              hyperlinks.write('<hyperlink ref="$a1" location="${escapeXmlAttr(target.substring(1))}"');
            } else {
              rels.add(target);
              hyperlinks.write('<hyperlink ref="$a1" r:id="rId${rels.length}"');
            }
            if (cell.l!.tooltip != null) hyperlinks.write(' tooltip="${escapeXmlAttr(cell.l!.tooltip!)}"');
            hyperlinks.write('/>');
          }
          _writeCell(b, cell, r, c, date1904);
        }
        b.write('</row>');
      }
    }
    b.write('</sheetData>');
    if (ws.autofilter != null) b.write('<autoFilter ref="${encodeRange(ws.autofilter!)}"/>');
    if (ws.merges.isNotEmpty) {
      b.write('<mergeCells count="${ws.merges.length}">');
      for (final m in ws.merges) {
        b.write('<mergeCell ref="${encodeRange(m)}"/>');
      }
      b.write('</mergeCells>');
    }
    if (hyperlinks.isNotEmpty) b.write('<hyperlinks>$hyperlinks</hyperlinks>');
    final m = ws.margins ?? const {'left': 0.7, 'right': 0.7, 'top': 0.75, 'bottom': 0.75, 'header': 0.3, 'footer': 0.3};
    b.write('<pageMargins left="${m['left'] ?? 0.7}" right="${m['right'] ?? 0.7}" top="${m['top'] ?? 0.75}"'
        ' bottom="${m['bottom'] ?? 0.75}" header="${m['header'] ?? 0.3}" footer="${m['footer'] ?? 0.3}"/>');
    String? commentsXml, vml;
    if (commentCells.isNotEmpty) {
      b.write('<legacyDrawing r:id="rId${rels.length + 2}"/>');
      commentsXml = _commentsXml(commentCells);
      vml = _vml(commentCells, idx);
    }
    b.write('</worksheet>');
    String? relsXml;
    if (rels.isNotEmpty || commentCells.isNotEmpty) {
      final rb = StringBuffer('$_xmlHeader<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
      for (var i = 0; i < rels.length; i++) {
        rb.write('<Relationship Id="rId${i + 1}" Type="$_relBase/hyperlink" '
            'Target="${escapeXmlAttr(rels[i])}" TargetMode="External"/>');
      }
      if (commentCells.isNotEmpty) {
        rb.write('<Relationship Id="rId${rels.length + 1}" Type="$_relBase/comments" Target="../comments${idx + 1}.xml"/>');
        rb.write('<Relationship Id="rId${rels.length + 2}" Type="$_relBase/vmlDrawing" '
            'Target="../drawings/vmlDrawing${idx + 1}.vml"/>');
      }
      rb.write('</Relationships>');
      relsXml = rb.toString();
    }
    return (b.toString(), relsXml, commentsXml, vml);
  }

  void _writeCell(StringBuffer b, Cell cell, int r, int c, bool date1904) {
    final a1 = encodeCellRC(r, c);
    Object? v = cell.v;
    var t = cell.t;
    var z = cell.z;
    if (t == CellType.d && v is DateTime && !opts.cellDates) {
      v = datenum(v, date1904: date1904);
      t = CellType.n;
      z ??= SSF.getTable()[14] ?? 'm/d/yy';
    }
    if (t == CellType.z && cell.f == null && cell.F == null) {
      final s = _xfFor(z, t);
      b.write('<c r="$a1"${s > 0 ? ' s="$s"' : ''}/>');
      return;
    }
    final s = _xfFor(z, cell.t == CellType.d ? CellType.d : t);
    b.write('<c r="$a1"');
    if (s > 0) b.write(' s="$s"');
    String? vstr;
    String? inline;
    switch (t) {
      case CellType.n:
        if (v is num) {
          if (v.isFinite) {
            vstr = jsNumberToString(v);
          } else {
            b.write(' t="e"');
            vstr = v.isNaN ? '#NUM!' : '#DIV/0!';
          }
        }
      case CellType.b:
        b.write(' t="b"');
        vstr = v == true ? '1' : '0';
      case CellType.e:
        b.write(' t="e"');
        vstr = cell.w ?? errorCodes[v] ?? '#N/A';
      case CellType.s:
        final str = v?.toString() ?? '';
        if (cell.f != null) {
          b.write(' t="str"');
          vstr = str;
        } else if (opts.bookSST) {
          b.write(' t="s"');
          vstr = '${_sst(str)}';
        } else {
          b.write(' t="inlineStr"');
          inline = str;
        }
      case CellType.d:
        b.write(' t="d"');
        vstr = v is DateTime ? v.toIso8601String().replaceFirst(RegExp(r'Z$'), '') : '$v';
      case CellType.z:
        break;
    }
    b.write('>');
    if (cell.f != null || cell.F != null) {
      final ref = cell.F;
      if (ref != null && cell.f != null && ref.startsWith(a1)) {
        b.write('<f t="array" ref="${escapeXmlAttr(ref)}">${_escapeOoxml(cell.f!)}</f>');
      } else if (cell.f != null && ref == null) {
        b.write('<f>${_escapeOoxml(cell.f!)}</f>');
      }
    }
    if (inline != null) {
      b.write(_needsSpacePreserve(inline)
          ? '<is><t xml:space="preserve">${_escapeOoxml(inline)}</t></is>'
          : '<is><t>${_escapeOoxml(inline)}</t></is>');
    } else if (vstr != null) {
      b.write('<v>${_escapeOoxml(vstr)}</v>');
    }
    b.write('</c>');
  }

  String _commentsXml(List<(int, int, Cell)> cells) {
    final authors = <String>[];
    for (final (_, _, cell) in cells) {
      for (final cm in cell.c!) {
        final a = cm.a ?? '';
        if (!authors.contains(a)) authors.add(a);
      }
    }
    final b = StringBuffer('$_xmlHeader<comments xmlns="$_nsMain"><authors>');
    for (final a in authors) {
      b.write('<author>${_escapeOoxml(a)}</author>');
    }
    b.write('</authors><commentList>');
    for (final (r, c, cell) in cells) {
      final first = cell.c!.first;
      final text = cell.c!.map((x) => x.t).join('\n');
      b.write('<comment ref="${encodeCellRC(r, c)}" authorId="${authors.indexOf(first.a ?? '')}">'
          '<text><t xml:space="preserve">${_escapeOoxml(text)}</t></text></comment>');
    }
    b.write('</commentList></comments>');
    return b.toString();
  }

  String _vml(List<(int, int, Cell)> cells, int idx) {
    final b = StringBuffer('<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office"'
        ' xmlns:x="urn:schemas-microsoft-com:office:excel">'
        '<o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="${idx + 1}"/></o:shapelayout>'
        '<v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe">'
        '<v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>');
    var id = 1024 * (idx + 1);
    for (final (r, c, cell) in cells) {
      final visible = !cell.commentsHidden;
      b.write('<v:shape id="_x0000_s${++id}" type="#_x0000_t202" style="position:absolute;margin-left:80pt;'
          'margin-top:5pt;width:104pt;height:64pt;z-index:1;visibility:${visible ? 'visible' : 'hidden'}" '
          'fillcolor="#ECFAD4" strokecolor="#edeaa1"><v:fill color2="#BEFF82" angle="-180" type="gradient"/>'
          '<v:shadow on="t" obscured="t"/><v:path o:connecttype="none"/>'
          '<v:textbox><div style="text-align:left"></div></v:textbox>'
          '<x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/>'
          '<x:Anchor>${c + 1}, 15, ${r}, 10, ${c + 3}, 15, ${r + 3}, 4</x:Anchor>'
          '<x:AutoFill>False</x:AutoFill><x:Row>$r</x:Row><x:Column>$c</x:Column>'
          '${visible ? '<x:Visible/>' : ''}</x:ClientData></v:shape>');
    }
    b.write('</xml>');
    return b.toString();
  }

  String _stylesXml() {
    final b = StringBuffer('$_xmlHeader<styleSheet xmlns="$_nsMain">');
    if (customFmts.isNotEmpty) {
      b.write('<numFmts count="${customFmts.length}">');
      customFmts.forEach((id, code) {
        b.write('<numFmt numFmtId="$id" formatCode="${escapeXmlAttr(code)}"/>');
      });
      b.write('</numFmts>');
    }
    b.write('<fonts count="1"><font><sz val="11"/><color theme="1"/><name val="Calibri"/>'
        '<family val="2"/><scheme val="minor"/></font></fonts>'
        '<fills count="2"><fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill></fills>'
        '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>');
    b.write('<cellXfs count="${xfFmts.length}">');
    for (final id in xfFmts) {
      b.write('<xf numFmtId="$id" fontId="0" fillId="0" borderId="0" xfId="0"'
          '${id != 0 ? ' applyNumberFormat="1"' : ''}/>');
    }
    b.write('</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
        '<dxfs count="0"/><tableStyles count="0" defaultTableStyle="TableStyleMedium9" defaultPivotStyle="PivotStyleMedium4"/>'
        '</styleSheet>');
    return b.toString();
  }

  String _sstXml() {
    final b = StringBuffer('$_xmlHeader<sst xmlns="$_nsMain" count="$sstCount" uniqueCount="${sst.length}">');
    for (final s in sst) {
      b.write(_needsSpacePreserve(s)
          ? '<si><t xml:space="preserve">${_escapeOoxml(s)}</t></si>'
          : '<si><t>${_escapeOoxml(s)}</t></si>');
    }
    b.write('</sst>');
    return b.toString();
  }
}

String _fmtNum(double v) {
  final s = v.toStringAsFixed(6);
  var e = s.length;
  while (e > 0 && s.codeUnitAt(e - 1) == 48) {
    e--;
  }
  if (e > 0 && s.codeUnitAt(e - 1) == 46) e--;
  return s.substring(0, e);
}

/// Generates the XLSX file.
Uint8List writeXlsx(WorkBook wb, WriteOptions opts) => _XlsxWriter(wb, opts).write();

/// Minimal Office theme (Excel complains about files without a theme in some cases).
const String _themeXml = '$_xmlHeader<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme">'
    '<a:themeElements><a:clrScheme name="Office">'
    '<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>'
    '<a:dk2><a:srgbClr val="1F497D"/></a:dk2><a:lt2><a:srgbClr val="EEECE1"/></a:lt2>'
    '<a:accent1><a:srgbClr val="4F81BD"/></a:accent1><a:accent2><a:srgbClr val="C0504D"/></a:accent2>'
    '<a:accent3><a:srgbClr val="9BBB59"/></a:accent3><a:accent4><a:srgbClr val="8064A2"/></a:accent4>'
    '<a:accent5><a:srgbClr val="4BACC6"/></a:accent5><a:accent6><a:srgbClr val="F79646"/></a:accent6>'
    '<a:hlink><a:srgbClr val="0000FF"/></a:hlink><a:folHlink><a:srgbClr val="800080"/></a:folHlink></a:clrScheme>'
    '<a:fontScheme name="Office"><a:majorFont><a:latin typeface="Cambria"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>'
    '<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>'
    '<a:fmtScheme name="Office"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill>'
    '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>'
    '<a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>'
    '<a:ln w="25400"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>'
    '<a:ln w="38100"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>'
    '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle>'
    '<a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
    '<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill>'
    '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements>'
    '<a:objectDefaults/><a:extraClrSchemeLst/></a:theme>';
