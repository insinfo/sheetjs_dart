/// Writing of XLSX, ported from SheetJS `bits/67_wsxml.js` (writing),
/// `72_wbxml.js`, `47_styxml.js`, `57_cmntxml.js`, `55_vml.js` and `86_writezip.js`.
library;

import 'dart:convert' show utf8;
import 'dart:typed_data';

import '../model/address.dart';
import '../model/cell.dart';
import '../model/sheet_features.dart';
import '../model/style.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';
import '../utils/utils.dart' show jsNumberToString;
import '../xml/byte_writer.dart';
import '../xml/escape.dart';
import '../zip/zip.dart';
import 'props.dart';
import 'xlsx_styles.dart';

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
    // every `_` that starts `_xHHHH_`, overlapping ones included
    s = s.replaceAll(RegExp(r'_(?=x[0-9A-Fa-f]{4}_)'), '_x005F_');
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

/// Relationships of a part (`_rels/*.rels`), numbered as they are added.
class _Rels {
  final StringBuffer _b = StringBuffer();
  var _n = 0;
  bool get isEmpty => _n == 0;

  /// Adds a relationship and returns its id.
  String add(String type, String target, {bool external = false}) {
    final id = 'rId${++_n}';
    _b.write('<Relationship Id="$id" Type="$_relBase/$type" Target="${escapeXmlAttr(target)}"'
        '${external ? ' TargetMode="External"' : ''}/>');
    return id;
  }

  String xml() => '$_xmlHeader<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '$_b</Relationships>';
}

class _SheetOut {
  /// The worksheet part, already UTF-8.
  final Uint8List xml;
  final String? rels, comments, vml, drawing, drawingRels;
  final List<String> tables;
  _SheetOut(this.xml, this.rels, this.comments, this.vml, this.drawing, this.drawingRels, this.tables);
}

class _XlsxWriter {
  final WorkBook wb;
  final WriteOptions opts;

  final Map<String, int> sstIndex = {};
  final List<String> sst = [];
  var sstCount = 0;

  final XlsxStyleWriter styles = XlsxStyleWriter();

  /// Images written to `xl/media`: (path, bytes).
  final List<(String, Uint8List)> media = [];
  final Set<String> mediaExt = {};
  var drawingCount = 0;
  var tableCount = 0;
  final Set<String> tableNames = {};

  _XlsxWriter(this.wb, this.opts);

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
    if (wb.sheetNames.isEmpty) throw StateError('The workbook has no sheets');
    final z = ZipWriter();
    final level = opts.compressionLevel;
    final compress = opts.compression;
    void add(String name, String content) => z.addString(name, content, compress: compress, level: level);

    final out = <_SheetOut>[];
    for (var i = 0; i < wb.sheetNames.length; i++) {
      final ws = wb.sheets[wb.sheetNames[i]] ?? WorkSheet();
      out.add(_writeSheet(ws, i));
    }

    final ct = StringBuffer('$_xmlHeader<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>');
    for (final ext in mediaExt) {
      ct.write('<Default Extension="$ext" ContentType="image/$ext"/>');
    }
    ct.write('<Override PartName="/xl/workbook.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
    var drawingNo = 0;
    for (var i = 0; i < out.length; i++) {
      ct.write('<Override PartName="/xl/worksheets/sheet${i + 1}.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
      if (out[i].comments != null) {
        ct.write('<Override PartName="/xl/comments${i + 1}.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml"/>');
      }
      if (out[i].drawing != null) {
        ct.write('<Override PartName="/xl/drawings/drawing${++drawingNo}.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>');
      }
    }
    for (var t = 1; t <= tableCount; t++) {
      ct.write('<Override PartName="/xl/tables/table$t.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml"/>');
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
    drawingNo = 0;
    var tableNo = 0;
    for (var i = 0; i < out.length; i++) {
      final o = out[i];
      z.addFile('xl/worksheets/sheet${i + 1}.xml', o.xml, compress: compress, level: level);
      if (o.rels != null) add('xl/worksheets/_rels/sheet${i + 1}.xml.rels', o.rels!);
      if (o.comments != null) add('xl/comments${i + 1}.xml', o.comments!);
      if (o.vml != null) add('xl/drawings/vmlDrawing${i + 1}.vml', o.vml!);
      if (o.drawing != null) {
        drawingNo++;
        add('xl/drawings/drawing$drawingNo.xml', o.drawing!);
        add('xl/drawings/_rels/drawing$drawingNo.xml.rels', o.drawingRels!);
      }
      for (final t in o.tables) {
        add('xl/tables/table${++tableNo}.xml', t);
      }
    }
    for (final (path, bytes) in media) {
      // images are already compressed
      z.addFile(path, bytes, compress: false);
    }
    add('xl/theme/theme1.xml', _themeXml);
    add('xl/styles.xml', styles.xml(_xmlHeader, _nsMain));
    if (sst.isNotEmpty) z.addFile('xl/sharedStrings.xml', _sstXml(), compress: compress, level: level);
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
      if (ws == null) continue;
      final q = _quoteSheet(wb.sheetNames[i]);
      final af = ws.autofilter;
      if (af != null && !names.any((n) => n.name == '_xlnm._FilterDatabase' && n.sheet == i)) {
        names.add(DefinedName('_xlnm._FilterDatabase', '$q!${_absRange(af)}', sheet: i, hidden: true));
      }
      // the sheet fields take precedence over names read from the file
      if (ws.printArea != null) {
        names.removeWhere((n) => n.name == '_xlnm.Print_Area' && n.sheet == i);
        names.add(DefinedName('_xlnm.Print_Area', '$q!${_absRange(ws.printArea!)}', sheet: i));
      }
      final tr = ws.printTitleRows, tc = ws.printTitleCols;
      if (tr != null || tc != null) {
        names.removeWhere((n) => n.name == '_xlnm.Print_Titles' && n.sheet == i);
        final parts = [
          if (tc != null) '$q!\$${encodeCol(tc.$1)}:\$${encodeCol(tc.$2)}',
          if (tr != null) '$q!\$${tr.$1 + 1}:\$${tr.$2 + 1}',
        ];
        names.add(DefinedName('_xlnm.Print_Titles', parts.join(','), sheet: i));
      }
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

  _SheetOut _writeSheet(WorkSheet ws, int idx) {
    final b = StringBuffer('$_xmlHeader<worksheet xmlns="$_nsMain" xmlns:r="$_nsR">');
    final ref = ws.ref;
    final ps = ws.pageSetup;
    if (ws.tabColor != null || (ps != null && ps.fitToPage)) {
      b.write('<sheetPr>');
      if (ws.tabColor != null) b.write(colorXml('tabColor', ws.tabColor!));
      if (ps != null && ps.fitToPage) b.write('<pageSetUpPr fitToPage="1"/>');
      b.write('</sheetPr>');
    }
    b.write('<dimension ref="${ref == null ? 'A1' : encodeRange(ref)}"/>');
    _writeView(b, ws.view, idx == 0);
    b.write('<sheetFormatPr');
    if (ws.defaultColWidth != null) b.write(' defaultColWidth="${_fmtNum(ws.defaultColWidth!)}"');
    b.write(' defaultRowHeight="${_fmtNum(ws.defaultRowHeight ?? 15)}"');
    if (ws.defaultRowHeight != null) b.write(' customHeight="1"');
    b.write('/>');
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
    // The rows go straight to UTF-8 bytes: on a large sheet, building one
    // string and encoding it afterwards costs more than the rest of the write.
    final head = b.toString();
    b.clear();
    final body = XmlByteWriter(ws.data.length * 64 + 1024);
    final colNames = <String>[];
    String colName(int c) {
      while (colNames.length <= c) {
        colNames.add(encodeCol(colNames.length));
      }
      return colNames[c];
    }

    final rels = _Rels();
    final hyperlinks = StringBuffer();
    final commentCells = <(int, int, Cell)>[];
    final rows = ws.rows;
    final date1904 = wb.workbook.props.date1904;
    if (ref != null || rows != null) {
      final first = ref?.s.r ?? 0;
      var last = ref == null ? -1 : (ws.data.length - 1 < ref.e.r ? ws.data.length - 1 : ref.e.r);
      if (rows != null && rows.length - 1 > last) last = rows.length - 1;
      for (var r = first; r <= last; r++) {
        final data = r < ws.data.length ? ws.data[r] : null;
        final ri = rows != null && r < rows.length ? rows[r] : null;
        final hasCells = data != null && data.any((c) => c != null);
        if (!hasCells && ri == null) continue;
        body.raw('<row r="');
        body.integer(r + 1);
        body.raw('"');
        if (ri != null) {
          final hpt = ri.hpt ?? (ri.hpx != null ? ri.hpx! * 72 / 96 : null);
          if (hpt != null) body.raw(' ht="${_fmtNum(hpt)}" customHeight="1"');
          if (ri.hidden) body.raw(' hidden="1"');
          if (ri.level != null && ri.level! > 0) body.raw(' outlineLevel="${ri.level}"');
        }
        if (!hasCells) {
          body.raw('/>');
          continue;
        }
        body.raw('>');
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
              hyperlinks.write('<hyperlink ref="$a1" r:id="${rels.add('hyperlink', target, external: true)}"');
            }
            if (cell.l!.tooltip != null) hyperlinks.write(' tooltip="${escapeXmlAttr(cell.l!.tooltip!)}"');
            hyperlinks.write('/>');
          }
          _writeCell(body, cell, r, c, colName(c), date1904);
        }
        body.raw('</row>');
      }
    }
    b.write('</sheetData>');
    if (ws.protection != null) _writeProtection(b, ws.protection!);
    if (ws.autofilter != null) b.write('<autoFilter ref="${encodeRange(ws.autofilter!)}"/>');
    if (ws.merges.isNotEmpty) {
      b.write('<mergeCells count="${ws.merges.length}">');
      for (final m in ws.merges) {
        b.write('<mergeCell ref="${encodeRange(m)}"/>');
      }
      b.write('</mergeCells>');
    }
    if (ws.conditionalFormats.isNotEmpty) _writeConditional(b, ws.conditionalFormats);
    if (ws.dataValidations.isNotEmpty) _writeValidations(b, ws.dataValidations);
    if (hyperlinks.isNotEmpty) b.write('<hyperlinks>$hyperlinks</hyperlinks>');
    if (ps != null && (ps.centerHorizontally || ps.centerVertically || ps.printGridLines || ps.printHeadings)) {
      b.write('<printOptions');
      if (ps.centerHorizontally) b.write(' horizontalCentered="1"');
      if (ps.centerVertically) b.write(' verticalCentered="1"');
      if (ps.printHeadings) b.write(' headings="1"');
      if (ps.printGridLines) b.write(' gridLines="1"');
      b.write('/>');
    }
    final m = ws.margins ?? const {'left': 0.7, 'right': 0.7, 'top': 0.75, 'bottom': 0.75, 'header': 0.3, 'footer': 0.3};
    b.write('<pageMargins left="${m['left'] ?? 0.7}" right="${m['right'] ?? 0.7}" top="${m['top'] ?? 0.75}"'
        ' bottom="${m['bottom'] ?? 0.75}" header="${m['header'] ?? 0.3}" footer="${m['footer'] ?? 0.3}"/>');
    if (ps != null) {
      final attrs = StringBuffer();
      if (ps.paperSize != null) attrs.write(' paperSize="${ps.paperSize}"');
      if (ps.scale != null) attrs.write(' scale="${ps.scale}"');
      if (ps.fitToWidth != null) attrs.write(' fitToWidth="${ps.fitToWidth}"');
      if (ps.fitToHeight != null) attrs.write(' fitToHeight="${ps.fitToHeight}"');
      if (ps.orientation != null) attrs.write(' orientation="${ps.orientation!.name}"');
      if (attrs.isNotEmpty) b.write('<pageSetup$attrs/>');
      if (ps.header != null || ps.footer != null) {
        b.write('<headerFooter>');
        if (ps.header != null) b.write('<oddHeader>${_escapeOoxml(ps.header!)}</oddHeader>');
        if (ps.footer != null) b.write('<oddFooter>${_escapeOoxml(ps.footer!)}</oddFooter>');
        b.write('</headerFooter>');
      }
    }
    String? drawing, drawingRels;
    if (ws.images.isNotEmpty) {
      final no = ++drawingCount;
      final d = _drawing(ws.images);
      drawing = d.$1;
      drawingRels = d.$2;
      b.write('<drawing r:id="${rels.add('drawing', '../drawings/drawing$no.xml')}"/>');
    }
    String? commentsXml, vml;
    if (commentCells.isNotEmpty) {
      rels.add('comments', '../comments${idx + 1}.xml');
      b.write('<legacyDrawing r:id="${rels.add('vmlDrawing', '../drawings/vmlDrawing${idx + 1}.vml')}"/>');
      commentsXml = _commentsXml(commentCells);
      vml = _vml(commentCells, idx);
    }
    final tables = <String>[];
    if (ws.tables.isNotEmpty) {
      final parts = StringBuffer();
      for (final t in ws.tables) {
        final id = ++tableCount;
        tables.add(_tableXml(ws, t, id));
        parts.write('<tablePart r:id="${rels.add('table', '../tables/table$id.xml')}"/>');
      }
      b.write('<tableParts count="${ws.tables.length}">$parts</tableParts>');
    }
    b.write('</worksheet>');
    final tail = utf8.encode(b.toString());
    final headBytes = utf8.encode(head);
    final xml = Uint8List(headBytes.length + body.length + tail.length)
      ..setRange(0, headBytes.length, headBytes)
      ..setRange(headBytes.length, headBytes.length + body.length, body.bytes)
      ..setRange(headBytes.length + body.length, headBytes.length + body.length + tail.length, tail);
    return _SheetOut(xml, rels.isEmpty ? null : rels.xml(), commentsXml, vml, drawing, drawingRels, tables);
  }

  void _writeView(StringBuffer b, SheetView? v, bool selected) {
    b.write('<sheetViews><sheetView');
    if (v != null) {
      if (!v.showGridLines) b.write(' showGridLines="0"');
      if (!v.showHeaders) b.write(' showRowColHeaders="0"');
      if (!v.showZeros) b.write(' showZeros="0"');
      if (v.rightToLeft) b.write(' rightToLeft="1"');
    }
    if (selected) b.write(' tabSelected="1"');
    if (v?.zoom != null) b.write(' zoomScale="${v!.zoom}" zoomScaleNormal="${v.zoom}"');
    b.write(' workbookViewId="0"');
    final fr = v?.frozenRows ?? 0, fc = v?.frozenCols ?? 0;
    final active = v?.activeCell;
    if (fr <= 0 && fc <= 0 && active == null) {
      b.write('/></sheetViews>');
      return;
    }
    b.write('>');
    String? pane;
    if (fr > 0 || fc > 0) {
      pane = fr > 0 && fc > 0 ? 'bottomRight' : (fr > 0 ? 'bottomLeft' : 'topRight');
      b.write('<pane');
      if (fc > 0) b.write(' xSplit="$fc"');
      if (fr > 0) b.write(' ySplit="$fr"');
      b.write(' topLeftCell="${encodeCellRC(fr, fc)}" activePane="$pane" state="frozen"/>');
    }
    final cell = active ?? (pane != null ? encodeCellRC(fr, fc) : 'A1');
    b.write('<selection${pane != null ? ' pane="$pane"' : ''} activeCell="$cell" sqref="$cell"/>');
    b.write('</sheetView></sheetViews>');
  }

  void _writeProtection(StringBuffer b, SheetProtection p) {
    b.write('<sheetProtection');
    final hash = p.password != null ? SheetProtection.legacyHash(p.password!) : p.passwordHash;
    if (hash != null) b.write(' password="$hash"');
    b.write(' sheet="1"');
    // OOXML: "1" = the action is protected (not allowed)
    if (!p.editObjects) b.write(' objects="1"');
    if (!p.editScenarios) b.write(' scenarios="1"');
    if (!p.selectLockedCells) b.write(' selectLockedCells="1"');
    if (!p.selectUnlockedCells) b.write(' selectUnlockedCells="1"');
    void allowed(String name, bool v) {
      if (v) b.write(' $name="0"');
    }

    allowed('formatCells', p.formatCells);
    allowed('formatColumns', p.formatColumns);
    allowed('formatRows', p.formatRows);
    allowed('insertColumns', p.insertColumns);
    allowed('insertRows', p.insertRows);
    allowed('insertHyperlinks', p.insertHyperlinks);
    allowed('deleteColumns', p.deleteColumns);
    allowed('deleteRows', p.deleteRows);
    allowed('sort', p.sort);
    allowed('autoFilter', p.autoFilter);
    allowed('pivotTables', p.pivotTables);
    b.write('/>');
  }

  void _writeConditional(StringBuffer b, List<ConditionalFormat> list) {
    var priority = 0;
    for (final cf in list) {
      if (cf.ranges.isEmpty || cf.rules.isEmpty) continue;
      final first = encodeCellRC(cf.ranges.first.s.r, cf.ranges.first.s.c);
      b.write('<conditionalFormatting sqref="${encodeRanges(cf.ranges)}">');
      for (final rule in cf.rules) {
        priority++;
        b.write('<cfRule type="${rule.type}"');
        if (rule.style != null) b.write(' dxfId="${styles.dxf(rule.style!)}"');
        b.write(' priority="${rule.priority ?? priority}"');
        if (rule.stopIfTrue) b.write(' stopIfTrue="1"');
        var formulas = rule.formulas;
        final text = rule.text;
        switch (rule.type) {
          case 'cellIs':
            b.write(' operator="${(rule.operator ?? CompareOperator.equal).name}"');
          case 'containsText' || 'notContainsText' || 'beginsWith' || 'endsWith':
            if (text != null) {
              final op = switch (rule.type) {
                'containsText' => 'containsText',
                'notContainsText' => 'notContains',
                _ => rule.type,
              };
              b.write(' operator="$op" text="${escapeXmlAttr(text)}"');
              if (formulas.isEmpty) {
                final q = '"${text.replaceAll('"', '""')}"';
                formulas = [
                  switch (rule.type) {
                    'containsText' => 'NOT(ISERROR(SEARCH($q,$first)))',
                    'notContainsText' => 'ISERROR(SEARCH($q,$first))',
                    'beginsWith' => 'LEFT($first,LEN($q))=$q',
                    _ => 'RIGHT($first,LEN($q))=$q',
                  }
                ];
              }
            }
          case 'top10':
            b.write(' rank="${rule.rank ?? 10}"');
            if (rule.percent) b.write(' percent="1"');
            if (rule.bottom) b.write(' bottom="1"');
        }
        if (rule.type == 'colorScale' || rule.type == 'dataBar') {
          b.write('><${rule.type}>');
          for (final v in rule.cfvos) {
            b.write('<cfvo type="${v.type}"${v.value != null ? ' val="${escapeXmlAttr(v.value!)}"' : ''}/>');
          }
          for (final c in rule.colors) {
            b.write(colorXml('color', c));
          }
          b.write('</${rule.type}></cfRule>');
          continue;
        }
        if (formulas.isEmpty) {
          b.write('/>');
          continue;
        }
        b.write('>');
        for (final f in formulas) {
          b.write('<formula>${_escapeOoxml(f.startsWith('=') ? f.substring(1) : f)}</formula>');
        }
        b.write('</cfRule>');
      }
      b.write('</conditionalFormatting>');
    }
  }

  void _writeValidations(StringBuffer b, List<DataValidation> list) {
    final valid = list.where((d) => d.ranges.isNotEmpty).toList();
    if (valid.isEmpty) return;
    b.write('<dataValidations count="${valid.length}">');
    for (final d in valid) {
      b.write('<dataValidation');
      if (d.type != ValidationType.any) b.write(' type="${d.type.xml}"');
      if (d.errorStyle != ValidationErrorStyle.stop) b.write(' errorStyle="${d.errorStyle.name}"');
      if (d.operator != null && d.operator != CompareOperator.between) b.write(' operator="${d.operator!.name}"');
      if (d.allowBlank) b.write(' allowBlank="1"');
      // OOXML: showDropDown="1" HIDES the in-cell drop-down
      if (!d.showDropDown) b.write(' showDropDown="1"');
      if (d.showInputMessage) b.write(' showInputMessage="1"');
      if (d.showErrorMessage) b.write(' showErrorMessage="1"');
      if (d.errorTitle != null) b.write(' errorTitle="${escapeXmlAttr(d.errorTitle!)}"');
      if (d.error != null) b.write(' error="${escapeXmlAttr(d.error!)}"');
      if (d.promptTitle != null) b.write(' promptTitle="${escapeXmlAttr(d.promptTitle!)}"');
      if (d.prompt != null) b.write(' prompt="${escapeXmlAttr(d.prompt!)}"');
      b.write(' sqref="${encodeRanges(d.ranges)}">');
      if (d.formula1 != null) b.write('<formula1>${_escapeOoxml(d.formula1!)}</formula1>');
      if (d.formula2 != null) b.write('<formula2>${_escapeOoxml(d.formula2!)}</formula2>');
      b.write('</dataValidation>');
    }
    b.write('</dataValidations>');
  }

  /// Drawing with the images of a sheet, and its relationships.
  (String, String) _drawing(List<SheetImage> images) {
    final d = StringBuffer('$_xmlHeader<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"'
        ' xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="$_nsR">');
    final rels = _Rels();
    var id = 1;
    for (final img in images) {
      final ext = img.extension;
      mediaExt.add(ext);
      final name = 'image${media.length + 1}.$ext';
      media.add(('xl/media/$name', img.bytes));
      final rid = rels.add('image', '../media/$name');
      var w = img.width, h = img.height;
      if (w == null || h == null) {
        final nat = img.naturalSize ?? (100, 100);
        if (w == null && h == null) {
          w = nat.$1;
          h = nat.$2;
        } else if (w == null) {
          w = (h! * nat.$1 / nat.$2).round();
        } else {
          h = (w * nat.$2 / nat.$1).round();
        }
      }
      const emu = 9525;
      id++;
      final descr = img.description == null ? '' : ' descr="${escapeXmlAttr(img.description!)}"';
      d.write('<xdr:oneCellAnchor><xdr:from><xdr:col>${img.col}</xdr:col><xdr:colOff>${img.offsetX * emu}</xdr:colOff>'
          '<xdr:row>${img.row}</xdr:row><xdr:rowOff>${img.offsetY * emu}</xdr:rowOff></xdr:from>'
          '<xdr:ext cx="${w * emu}" cy="${h * emu}"/>'
          '<xdr:pic><xdr:nvPicPr><xdr:cNvPr id="$id" name="Picture ${id - 1}"$descr/>'
          '<xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr>'
          '<xdr:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>'
          '<xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${w * emu}" cy="${h * emu}"/></a:xfrm>'
          '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor>');
    }
    d.write('</xdr:wsDr>');
    return (d.toString(), rels.xml());
  }

  String _tableXml(WorkSheet ws, SheetTable t, int id) {
    var name = t.name ?? 'Table$id';
    while (!tableNames.add(name.toLowerCase())) {
      name = '${name}_$id';
    }
    final r = t.range;
    final used = <String>{};
    final cols = StringBuffer();
    for (var c = r.s.c; c <= r.e.c; c++) {
      final cell = ws.cellAt(r.s.r, c);
      var col = cell == null || cell.v == null ? '' : (cell.w ?? cell.v.toString());
      col = col.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
      if (col.isEmpty) col = 'Column${c - r.s.c + 1}';
      var unique = col;
      for (var k = 2; !used.add(unique.toLowerCase()); k++) {
        unique = '$col$k';
      }
      cols.write('<tableColumn id="${c - r.s.c + 1}" name="${escapeXmlAttr(unique)}"/>');
    }
    final ref = encodeRange(r);
    return '$_xmlHeader<table xmlns="$_nsMain" id="$id" name="${escapeXmlAttr(name)}" '
        'displayName="${escapeXmlAttr(name)}" ref="$ref" totalsRowShown="0">'
        '${t.showFilterButton ? '<autoFilter ref="$ref"/>' : ''}'
        '<tableColumns count="${r.e.c - r.s.c + 1}">$cols</tableColumns>'
        '<tableStyleInfo name="${escapeXmlAttr(t.style)}" showFirstColumn="${t.showFirstColumn ? 1 : 0}" '
        'showLastColumn="${t.showLastColumn ? 1 : 0}" showRowStripes="${t.showRowStripes ? 1 : 0}" '
        'showColumnStripes="${t.showColumnStripes ? 1 : 0}"/></table>';
  }

  void _writeCell(XmlByteWriter b, Cell cell, int r, int c, String col, bool date1904) {
    Object? v = cell.v;
    var t = cell.t;
    var z = cell.z;
    final st = cell.s;
    final style = st is CellStyle ? st : null;
    if (t == CellType.d) {
      z ??= style?.numFmt ?? SSF.getTable()[14] ?? 'm/d/yy';
      if (v is DateTime && !opts.cellDates) {
        v = datenum(v, date1904: date1904);
        t = CellType.n;
      }
    }
    final s = styles.xf(z, style);
    b.raw('<c r="');
    b.raw(col);
    b.integer(r + 1);
    b.raw('"');
    if (s > 0) {
      b.raw(' s="');
      b.integer(s);
      b.raw('"');
    }
    if (t == CellType.z && cell.f == null && cell.F == null) {
      b.raw('/>');
      return;
    }
    String? vstr;
    String? inline;
    switch (t) {
      case CellType.n:
        if (v is num) {
          if (v.isFinite) {
            vstr = jsNumberToString(v);
          } else {
            b.raw(' t="e"');
            vstr = v.isNaN ? '#NUM!' : '#DIV/0!';
          }
        }
      case CellType.b:
        b.raw(' t="b"');
        vstr = v == true ? '1' : '0';
      case CellType.e:
        b.raw(' t="e"');
        vstr = cell.w ?? errorCodes[v] ?? '#N/A';
      case CellType.s:
        final str = v?.toString() ?? '';
        if (cell.f != null) {
          b.raw(' t="str"');
          vstr = str;
        } else if (opts.bookSST) {
          b.raw(' t="s"><v>');
          b.integer(_sst(str));
          b.raw('</v></c>');
          return;
        } else {
          b.raw(' t="inlineStr"');
          inline = str;
        }
      case CellType.d:
        b.raw(' t="d"');
        vstr = v is DateTime ? v.toIso8601String().replaceFirst(RegExp(r'Z$'), '') : '$v';
      case CellType.z:
        break;
    }
    b.raw('>');
    if (cell.f != null || cell.F != null) {
      final ref = cell.F;
      if (ref != null && cell.f != null && ref.startsWith(encodeCellRC(r, c))) {
        b.raw('<f t="array" ref="${escapeXmlAttr(ref)}">${_escapeOoxml(cell.f!)}</f>');
      } else if (cell.f != null && ref == null) {
        b.raw('<f>${_escapeOoxml(cell.f!)}</f>');
      }
    }
    if (inline != null) {
      b.raw(_needsSpacePreserve(inline) ? '<is><t xml:space="preserve">' : '<is><t>');
      b.ooxmlText(inline);
      b.raw('</t></is>');
    } else if (vstr != null) {
      b.raw('<v>');
      b.ooxmlText(vstr);
      b.raw('</v>');
    }
    b.raw('</c>');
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

  Uint8List _sstXml() {
    final b = XmlByteWriter(sst.length * 32 + 1024)
      ..raw('$_xmlHeader<sst xmlns="$_nsMain" count="$sstCount" uniqueCount="${sst.length}">');
    for (final s in sst) {
      b.raw(_needsSpacePreserve(s) ? '<si><t xml:space="preserve">' : '<si><t>');
      b.ooxmlText(s);
      b.raw('</t></si>');
    }
    b.raw('</sst>');
    return b.bytes;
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
