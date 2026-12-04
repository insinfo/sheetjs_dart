/// Escrita de ODS e FODS, portada de `bits/81_writeods.js` do SheetJS.
///
/// Diferenças em relação ao SheetJS:
/// - sequências de células e linhas vazias saem com `number-columns-repeated`
///   e `number-rows-repeated` (o SheetJS escreve uma célula vazia por vez);
/// - células de erro são gravadas (no SheetJS é um TODO);
/// - colunas e linhas com largura/altura viram estilos `co*`/`ro*`.
library;

import 'dart:typed_data';

import '../model/address.dart';
import '../model/cell.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../utils/utils.dart' show jsNumberToString;
import '../xml/escape.dart';
import '../zip/zip.dart';
import 'ods_formula.dart';
import 'props.dart';

const String _xmlHeader = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

const String _nsAttrs = ' xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"'
    ' xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0"'
    ' xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0"'
    ' xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"'
    ' xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"'
    ' xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"'
    ' xmlns:xlink="http://www.w3.org/1999/xlink"'
    ' xmlns:dc="http://purl.org/dc/elements/1.1/"'
    ' xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0"'
    ' xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0"'
    ' xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0"'
    ' xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0"'
    ' xmlns:chart="urn:oasis:names:tc:opendocument:xmlns:chart:1.0"'
    ' xmlns:dr3d="urn:oasis:names:tc:opendocument:xmlns:dr3d:1.0"'
    ' xmlns:math="http://www.w3.org/1998/Math/MathML"'
    ' xmlns:form="urn:oasis:names:tc:opendocument:xmlns:form:1.0"'
    ' xmlns:script="urn:oasis:names:tc:opendocument:xmlns:script:1.0"'
    ' xmlns:ooo="http://openoffice.org/2004/office"'
    ' xmlns:ooow="http://openoffice.org/2004/writer"'
    ' xmlns:oooc="http://openoffice.org/2004/calc"'
    ' xmlns:dom="http://www.w3.org/2001/xml-events"'
    ' xmlns:xforms="http://www.w3.org/2002/xforms"'
    ' xmlns:xsd="http://www.w3.org/2001/XMLSchema"'
    ' xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"'
    ' xmlns:rpt="http://openoffice.org/2005/report"'
    ' xmlns:of="urn:oasis:names:tc:opendocument:xmlns:of:1.2"'
    ' xmlns:xhtml="http://www.w3.org/1999/xhtml"'
    ' xmlns:grddl="http://www.w3.org/2003/g/data-view#"'
    ' xmlns:tableooo="http://openoffice.org/2009/table"'
    ' xmlns:drawooo="http://openoffice.org/2010/draw"'
    ' xmlns:calcext="urn:org:documentfoundation:names:experimental:calc:xmlns:calcext:1.0"'
    ' xmlns:loext="urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0"'
    ' xmlns:field="urn:openoffice:names:experimental:ooo-ms-interop:xmlns:field:1.0"'
    ' xmlns:formx="urn:openoffice:names:experimental:ooxml-odf-interop:xmlns:form:1.0"'
    ' xmlns:css3t="http://www.w3.org/TR/css3-text/"'
    ' office:version="1.2"';

const String _stylesXml = '$_xmlHeader<office:document-styles'
    ' xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"'
    ' xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0"'
    ' xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0"'
    ' xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"'
    ' xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"'
    ' xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"'
    ' xmlns:xlink="http://www.w3.org/1999/xlink"'
    ' xmlns:dc="http://purl.org/dc/elements/1.1/"'
    ' xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0"'
    ' xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0"'
    ' xmlns:of="urn:oasis:names:tc:opendocument:xmlns:of:1.2"'
    ' office:version="1.2">'
    '<office:master-styles><style:master-page style:name="mp1" style:page-layout-name="mp1">'
    '<style:header/><style:header-left style:display="false"/>'
    '<style:footer/><style:footer-left style:display="false"/>'
    '</style:master-page></office:master-styles></office:document-styles>';

/// Texto de célula em `<text:p>` (`write_text_p`).
String writeTextP(String text, {bool span = false}) {
  final esc = escapeXmlText(text);
  final b = StringBuffer();
  var i = 0;
  final n = esc.length;
  while (i < n) {
    final c = esc.codeUnitAt(i);
    if (c == 32) {
      var j = i;
      while (j < n && esc.codeUnitAt(j) == 32) {
        j++;
      }
      final len = j - i;
      if (len >= 2) {
        b.write('<text:s text:c="$len"/>');
      } else if (i == 0 || j == n) {
        b.write('<text:s/>');
      } else {
        b.write(' ');
      }
      i = j;
      continue;
    }
    if (c == 9) {
      b.write('<text:tab/>');
    } else if (c == 10) {
      b.write(span ? '<text:line-break/>' : '</text:p><text:p>');
    } else if (c != 13) {
      b.writeCharCode(c);
    }
    i++;
  }
  return b.toString();
}

/// Formato do Excel → `<number:*-style>` (`write_number_format_ods`).
/// Devolve `''` quando não há equivalente.
String writeNumberFormatOds(String nf, String name) {
  var type = 'number';
  final payload = StringBuffer();
  final nopts = <String, String>{'style:name': name};
  nf = nf.replaceAll(r'"$"', r'$');
  var i = 0;
  String c;

  String readQuoted(String s, int start, void Function(int) setI) {
    // s[start] == '"'
    final b = StringBuffer();
    var k = start + 1;
    while (k < s.length) {
      if (s[k] == '"') {
        if (k + 1 < s.length && s[k + 1] == '"') {
          b.write('"');
          k += 2;
          continue;
        }
        break;
      }
      b.write(s[k]);
      k++;
    }
    setI(k);
    return b.toString();
  }

  body:
  {
    final semi = nf.indexOf(';');
    if (semi > -1) nf = nf.substring(0, semi);
    // cores e condições não têm equivalente direto aqui
    nf = nf.replaceAll(RegExp(r'\[(?:Red|Black|Blue|Green|Cyan|Magenta|White|Yellow|Color\d+)\]', caseSensitive: false), '');
    if (nf == '@') {
      type = 'text';
      payload.write('<number:text-content/>');
      break body;
    }
    if (nf.contains(r'$')) type = 'currency';

    if (nf.isNotEmpty && nf[0] == '"') {
      var end = 0;
      final txt = readQuoted(nf, 0, (k) => end = k);
      if (end + 1 < nf.length && nf[end + 1] == '*') {
        end++;
        payload.write('<number:fill-character>${escapeXmlText(txt)}</number:fill-character>');
      } else {
        payload.write('<number:text>${escapeXmlText(txt)}</number:text>');
      }
      nf = nf.substring(end + 1);
      i = 0;
    }

    var t = RegExp(r'# (\?+)/(\?+)').firstMatch(nf);
    if (t != null) {
      final a = int.parse(t.group(1)!.replaceAll('?', '9'));
      final b = int.parse(t.group(2)!.replaceAll('?', '9'));
      payload.write('<number:fraction number:min-integer-digits="0" number:min-numerator-digits="${t.group(1)!.length}"'
          ' number:max-denominator-value="${a > b ? a : b}"/>');
      break body;
    }
    t = RegExp(r'# (\?+)/(\d+)').firstMatch(nf);
    if (t != null) {
      payload.write('<number:fraction number:min-integer-digits="0" number:min-numerator-digits="${t.group(1)!.length}"'
          ' number:denominator-value="${int.parse(t.group(2)!)}"/>');
      break body;
    }

    t = RegExp(r'\b(\d+)(\.\d+|)%').firstMatch(nf);
    if (t != null) {
      type = 'percentage';
      final dec = t.group(2)!.isEmpty ? 0 : t.group(2)!.length - 1;
      payload.write('<number:number number:decimal-places="$dec" number:min-decimal-places="$dec"'
          ' number:min-integer-digits="${t.group(1)!.length}"/><number:text>%</number:text>');
      break body;
    }

    var hasTime = false;
    if (nf.isNotEmpty && 'ymd'.contains(nf[0].toLowerCase())) {
      type = 'date';
      k:
      for (; i < nf.length; ++i) {
        c = nf[i].toLowerCase();
        switch (c) {
          case 'h':
          case 's':
            hasTime = true;
            --i;
            break k;
          case 'm':
          case 'y':
          case 'd':
            if (c == 'm') {
              var toTime = false;
              for (var h = i + 1; h < nf.length; ++h) {
                final ch = nf[h].toLowerCase();
                if (ch == 'y' || ch == 'd') break;
                if (ch == 'h' || ch == 's') {
                  toTime = true;
                  break;
                }
              }
              if (toTime) {
                hasTime = true;
                --i;
                break k;
              }
            }
            while (i + 1 < nf.length && nf[i + 1].toLowerCase() == c[0]) {
              c += c[0];
              i++;
            }
            switch (c) {
              case 'y':
              case 'yy':
                payload.write('<number:year/>');
              case 'yyy':
              case 'yyyy':
                payload.write('<number:year number:style="long"/>');
              case 'm':
              case 'mm':
              case 'mmm':
              case 'mmmm':
              case 'mmmmm':
                payload.write('<number:month number:style="${c.length.isOdd ? 'short' : 'long'}"'
                    ' number:textual="${c.length >= 3 ? 'true' : 'false'}"/>');
              case 'd':
              case 'dd':
                payload.write('<number:day number:style="${c.length.isOdd ? 'short' : 'long'}"/>');
              case 'ddd':
              case 'dddd':
                payload.write('<number:day-of-week number:style="${c.length.isOdd ? 'short' : 'long'}"/>');
            }
          case '"':
            var end = i;
            final txt = readQuoted(nf, i, (k) => end = k);
            i = end;
            payload.write('<number:text>${escapeXmlText(txt)}</number:text>');
          case r'\':
            if (i + 1 < nf.length) payload.write('<number:text>${escapeXmlText(nf[++i])}</number:text>');
          case '/':
          case ':':
          case '-':
          case '.':
          case ' ':
          case ',':
            payload.write('<number:text>${escapeXmlText(c)}</number:text>');
          default:
            break;
        }
      }
      if (!hasTime) break body;
      nf = nf.substring(i + 1);
      i = 0;
    }
    if (RegExp(r'^\[?[hms]', caseSensitive: false).hasMatch(nf)) {
      if (type == 'number') type = 'time';
      if (nf.contains('[')) {
        nf = nf.replaceAll(RegExp(r'[\[\]]'), '');
        nopts['number:truncate-on-overflow'] = 'false';
      }
      for (; i < nf.length; ++i) {
        c = nf[i].toLowerCase();
        switch (c) {
          case 'h':
          case 'm':
          case 's':
            while (i + 1 < nf.length && nf[i + 1].toLowerCase() == c[0]) {
              c += c[0];
              i++;
            }
            switch (c[0]) {
              case 'h':
                payload.write('<number:hours number:style="${c.length.isOdd ? 'short' : 'long'}"/>');
              case 'm':
                payload.write('<number:minutes number:style="${c.length.isOdd ? 'short' : 'long'}"/>');
              case 's':
                var dec = 0;
                if (i + 1 < nf.length && nf[i + 1] == '.') {
                  i++;
                  while (i + 1 < nf.length && nf[i + 1] == '0') {
                    dec++;
                    i++;
                  }
                }
                payload.write('<number:seconds number:style="${c.length >= 2 ? 'long' : 'short'}"'
                    '${dec > 0 ? ' number:decimal-places="$dec"' : ''}/>');
            }
          case '"':
            var end = i;
            final txt = readQuoted(nf, i, (k) => end = k);
            i = end;
            payload.write('<number:text>${escapeXmlText(txt)}</number:text>');
          case '/':
          case ':':
          case ' ':
          case '.':
            payload.write('<number:text>${escapeXmlText(c)}</number:text>');
          case 'a':
            if (nf.length >= i + 3 && nf.substring(i, i + 3).toLowerCase() == 'a/p') {
              payload.write('<number:am-pm/>');
              i += 2;
            } else if (nf.length >= i + 5 && nf.substring(i, i + 5).toLowerCase() == 'am/pm') {
              payload.write('<number:am-pm/>');
              i += 4;
            }
          default:
            break;
        }
      }
      break body;
    }

    if (nf.isNotEmpty && nf[0] == r'$') {
      payload.write('<number:currency-symbol number:language="en" number:country="US">\$</number:currency-symbol>');
      nf = nf.substring(1);
    }
    // [$R$-416] → símbolo de moeda
    final cur = RegExp(r'\[\$([^\]-]*)(?:-[0-9A-Fa-f]+)?\]').firstMatch(nf);
    if (cur != null) {
      type = 'currency';
      if (cur.start == 0) {
        payload.write('<number:currency-symbol>${escapeXmlText(cur.group(1)!)}</number:currency-symbol>');
      }
      nf = nf.replaceFirst(cur.group(0)!, '');
    }
    i = 0;
    while (i < nf.length && (nf[i] == ' ' || nf[i] == '"')) {
      if (nf[i] == '"') {
        var end = i;
        final txt = readQuoted(nf, i, (k) => end = k);
        payload.write('<number:text>${escapeXmlText(txt)}</number:text>');
        i = end + 1;
      } else {
        payload.write('<number:text> </number:text>');
        i++;
      }
    }
    nf = nf.substring(i);
    final np = RegExp(r'([#0][0#,]*)(\.[0#]*|)(E[+]?0*|)', caseSensitive: false).firstMatch(nf);
    if (np == null || np.group(0)!.isEmpty) {
      if (payload.isEmpty) return '';
      break body;
    }
    final base = np.group(1)!.replaceAll(',', '');
    final minInt = base.contains('0') ? base.length - base.indexOf('0') : 0;
    final sci = np.group(3)!.isNotEmpty;
    final dec = np.group(2)!.isEmpty ? 0 : np.group(2)!.length - 1;
    payload.write('<number:${sci ? 'scientific-' : ''}number number:min-integer-digits="$minInt"');
    if (np.group(0)!.contains(',')) payload.write(' number:grouping="true"');
    payload.write(' number:decimal-places="$dec"');
    if (dec > 0) payload.write(' number:min-decimal-places="${'0'.allMatches(np.group(2)!).length}"');
    if (sci) {
      if (np.group(3)!.contains('+')) payload.write(' number:forced-exponent-sign="true"');
      payload.write(' number:min-exponent-digits="${RegExp('0+').firstMatch(np.group(3)!)?.group(0)?.length ?? 1}"');
    }
    payload.write('/>');
    final rest = nf.substring(np.end);
    if (rest.isNotEmpty) {
      var txt = rest;
      if (txt.startsWith('"')) {
        txt = readQuoted(txt, 0, (_) {});
      } else if (cur != null && cur.start > 0) {
        txt = txt.trim().isEmpty ? '' : txt;
      }
      if (cur != null && cur.start > 0) {
        if (txt.isNotEmpty) payload.write('<number:text>${escapeXmlText(txt)}</number:text>');
        payload.write('<number:currency-symbol>${escapeXmlText(cur.group(1)!)}</number:currency-symbol>');
      } else if (txt.isNotEmpty && txt != '_)' && txt != '_ ') {
        payload.write('<number:text>${escapeXmlText(txt.replaceAll('_)', ' '))}</number:text>');
      }
    }
  }

  if (payload.isEmpty) return '';
  final attrs = nopts.entries.map((e) => ' ${e.key}="${escapeXmlAttr(e.value)}"').join();
  return '<number:$type-style$attrs>$payload</number:$type-style>';
}

String _writeNamesOds(List<DefinedName> names, int idx) {
  final scoped = names.where((n) => n.sheet == (idx == -1 ? null : idx)).toList();
  if (scoped.isEmpty) return '';
  final b = StringBuffer('<table:named-expressions>');
  for (final name in scoped) {
    final ref = name.ref.startsWith('=') ? name.ref.substring(1) : name.ref;
    if (!ref.contains('!')) {
      b.write('<table:named-expression table:name="${escapeXmlAttr(name.name)}"'
          ' table:expression="${escapeXmlAttr(csfToOdsFormula(ref))}"/>');
      continue;
    }
    final odsref = '${idx == -1 ? r'$' : ''}${csfToOds3D(ref)}';
    final base = odsref.replaceFirst(RegExp(r'[.][^.]*$'), r'.$A$1');
    b.write('<table:named-range table:name="${escapeXmlAttr(name.name)}"'
        ' table:cell-range-address="${escapeXmlAttr(odsref)}"'
        ' table:base-cell-address="${escapeXmlAttr(base)}"/>');
  }
  b.write('</table:named-expressions>');
  return b.toString();
}

class _OdsWriter {
  final WorkBook wb;
  final bool fods;
  final StringBuffer o = StringBuffer();
  final Map<String, String> nfs = {};
  final Map<String, String> colStyles = {};
  final Map<String, String> rowStyles = {};

  _OdsWriter(this.wb, this.fods);

  bool get date1904 => wb.workbook.props.date1904;

  String write() {
    o.write(_xmlHeader);
    if (fods) {
      o.write('<office:document$_nsAttrs'
          ' xmlns:config="urn:oasis:names:tc:opendocument:xmlns:config:1.0"'
          ' office:mimetype="application/vnd.oasis.opendocument.spreadsheet">');
      o.write('<office:meta><meta:generator>SheetJS Dart</meta:generator>${odsMetaBody(wb.props)}</office:meta>');
    } else {
      o.write('<office:document-content$_nsAttrs>');
    }
    _automaticStyles();
    o.write('<office:body><office:spreadsheet>');
    if (date1904) {
      o.write('<table:calculation-settings table:case-sensitive="false"'
          ' table:search-criteria-must-apply-to-whole-cell="true" table:use-wildcards="true"'
          ' table:use-regular-expressions="false" table:automatic-find-labels="false">'
          '<table:null-date table:date-value="1904-01-01"/></table:calculation-settings>');
    }
    for (var i = 0; i < wb.sheetNames.length; i++) {
      final ws = wb.sheets[wb.sheetNames[i]];
      if (ws != null) _writeSheet(ws, i);
    }
    o.write(_writeNamesOds(wb.workbook.names, -1));
    o.write('</office:spreadsheet></office:body>');
    o.write(fods ? '</office:document>' : '</office:document-content>');
    return o.toString();
  }

  void _automaticStyles() {
    o.write('<office:automatic-styles>');
    var cidx = 0, ridx = 0;
    for (final n in wb.sheetNames) {
      final ws = wb.sheets[n];
      if (ws == null) continue;
      final cols = ws.cols;
      if (cols != null) {
        for (final col in cols) {
          if (col == null) continue;
          final wpx = col.wpx ?? (col.wch != null ? col.wch! * 7 + 5 : (col.width != null ? col.width! * 7 : null));
          if (wpx == null) continue;
          final key = wpx.toStringAsFixed(2);
          if (colStyles.containsKey(key)) continue;
          final name = 'co${cidx++}';
          colStyles[key] = name;
          o.write('<style:style style:name="$name" style:family="table-column">'
              '<style:table-column-properties fo:break-before="auto" style:column-width="${_px(wpx)}"/>'
              '</style:style>');
        }
      }
      final rows = ws.rows;
      if (rows != null) {
        for (final row in rows) {
          if (row == null) continue;
          final hpx = row.hpx ?? (row.hpt != null ? row.hpt! * 96 / 72 : null);
          if (hpx == null) continue;
          final key = hpx.toStringAsFixed(2);
          if (rowStyles.containsKey(key)) continue;
          final name = 'ro${ridx++}';
          rowStyles[key] = name;
          o.write('<style:style style:name="$name" style:family="table-row">'
              '<style:table-row-properties fo:break-before="auto" style:row-height="${_px(hpx)}"/>'
              '</style:style>');
        }
      }
    }
    o.write('<style:style style:name="ta1" style:family="table" style:master-page-name="mp1">'
        '<style:table-properties table:display="true" style:writing-mode="lr-tb"/></style:style>');
    o.write('<style:style style:name="ta2" style:family="table" style:master-page-name="mp1">'
        '<style:table-properties table:display="false" style:writing-mode="lr-tb"/></style:style>');
    o.write('<number:date-style style:name="N37" number:automatic-order="true">'
        '<number:month number:style="long"/><number:text>/</number:text>'
        '<number:day number:style="long"/><number:text>/</number:text>'
        '<number:year/></number:date-style>');
    var nfi = 69;
    for (final n in wb.sheetNames) {
      final ws = wb.sheets[n];
      if (ws == null) continue;
      for (final row in ws.data) {
        if (row == null) continue;
        for (final c in row) {
          final z = c?.z;
          if (z == null || z.toLowerCase() == 'general' || nfs.containsKey(z)) continue;
          final out = writeNumberFormatOds(z, 'N$nfi');
          if (out.isNotEmpty) {
            nfs[z] = 'N$nfi';
            ++nfi;
            o.write(out);
          }
        }
      }
    }
    o.write('<style:style style:name="ce1" style:family="table-cell" style:parent-style-name="Default"'
        ' style:data-style-name="N37"/>');
    for (final v in nfs.values) {
      o.write('<style:style style:name="ce${v.substring(1)}" style:family="table-cell"'
          ' style:parent-style-name="Default" style:data-style-name="$v"/>');
    }
    o.write('</office:automatic-styles>');
  }

  static String _px(double v) {
    final s = v.toStringAsFixed(2);
    return '${s.endsWith('.00') ? s.substring(0, s.length - 3) : s}px';
  }

  void _writeSheet(WorkSheet ws, int i) {
    final hidden = i < wb.workbook.sheets.length && wb.workbook.sheets[i].hidden != 0;
    o.write('<table:table table:name="${escapeXmlAttr(wb.sheetNames[i])}"'
        ' table:style-name="${hidden ? 'ta2' : 'ta1'}">');
    final range = ws.ref ?? CellRange.fromBounds(0, 0, 0, 0);
    final cols = ws.cols;
    if (cols != null) {
      for (var c = 0; c <= range.e.c; ++c) {
        final col = c < cols.length ? cols[c] : null;
        String? st;
        if (col != null) {
          final wpx = col.wpx ?? (col.wch != null ? col.wch! * 7 + 5 : (col.width != null ? col.width! * 7 : null));
          if (wpx != null) st = colStyles[wpx.toStringAsFixed(2)];
        }
        o.write('<table:table-column');
        if (st != null) o.write(' table:style-name="$st"');
        if (col?.hidden ?? false) o.write(' table:visibility="collapse"');
        o.write('/>');
      }
    }
    // merges indexados por linha para não varrer a lista em cada célula
    final merges = ws.merges;
    final rows = ws.rows;
    String? rowAttrs(int r) {
      final row = rows != null && r < rows.length ? rows[r] : null;
      if (row == null) return null;
      final b = StringBuffer();
      final hpx = row.hpx ?? (row.hpt != null ? row.hpt! * 96 / 72 : null);
      if (hpx != null) b.write(' table:style-name="${rowStyles[hpx.toStringAsFixed(2)]}"');
      if (row.hidden) b.write(' table:visibility="collapse"');
      return b.isEmpty ? null : b.toString();
    }

    // linhas antes do início do intervalo
    var r = 0;
    while (r < range.s.r) {
      final attrs = rowAttrs(r);
      var run = 1;
      if (attrs == null) {
        while (r + run < range.s.r && rowAttrs(r + run) == null) {
          run++;
        }
      }
      o.write('<table:table-row${attrs ?? ''}${run > 1 ? ' table:number-rows-repeated="$run"' : ''}>'
          '<table:table-cell/></table:table-row>');
      r += run;
    }
    for (; r <= range.e.r; ++r) {
      final data = r < ws.data.length ? ws.data[r] : null;
      final attrs = rowAttrs(r);
      final rowMerges = merges.isEmpty ? const <CellRange>[] : merges.where((m) => m.s.r <= r && m.e.r >= r).toList();
      if ((data == null || data.every((c) => c == null)) && rowMerges.isEmpty) {
        // sequência de linhas vazias
        var run = 1;
        if (attrs == null) {
          while (r + run <= range.e.r) {
            final d = r + run < ws.data.length ? ws.data[r + run] : null;
            if (d != null && d.any((c) => c != null)) break;
            if (rowAttrs(r + run) != null) break;
            if (merges.any((m) => m.s.r <= r + run && m.e.r >= r + run)) break;
            run++;
          }
        }
        o.write('<table:table-row${attrs ?? ''}${run > 1 ? ' table:number-rows-repeated="$run"' : ''}>'
            '<table:table-cell${range.e.c > 0 ? ' table:number-columns-repeated="${range.e.c + 1}"' : ''}/>'
            '</table:table-row>');
        r += run - 1;
        continue;
      }
      o.write('<table:table-row${attrs ?? ''}>');
      var empty = 0;
      void flushEmpty() {
        if (empty == 0) return;
        o.write(empty == 1 ? '<table:table-cell/>' : '<table:table-cell table:number-columns-repeated="$empty"/>');
        empty = 0;
      }

      for (var c = 0; c <= range.e.c; ++c) {
        var skip = false;
        int? spanC, spanR;
        for (final m in rowMerges) {
          if (m.s.c > c || m.e.c < c) continue;
          if (m.s.c != c || m.s.r != r) {
            skip = true;
          } else {
            spanC = m.e.c - m.s.c + 1;
            spanR = m.e.r - m.s.r + 1;
          }
          break;
        }
        if (skip) {
          flushEmpty();
          o.write('<table:covered-table-cell/>');
          continue;
        }
        final cell = data != null && c < data.length ? data[c] : null;
        if (cell == null && spanC == null) {
          empty++;
          continue;
        }
        flushEmpty();
        _writeCell(cell, r, c, spanC, spanR);
      }
      // células vazias no fim da linha não precisam ser escritas
      empty = 0;
      o.write('</table:table-row>');
    }
    o.write(_writeNamesOds(wb.workbook.names, i));
    o.write('</table:table>');
  }

  void _writeCell(Cell? cell, int r, int c, int? spanC, int? spanR) {
    final ct = <String, String>{};
    if (spanC != null) {
      ct['table:number-columns-spanned'] = '$spanC';
      ct['table:number-rows-spanned'] = '$spanR';
    }
    if (cell == null) {
      _emit(ct, null);
      return;
    }
    if (cell.f != null) {
      ct['table:formula'] = csfToOdsFormula(cell.f!);
      if (cell.F != null) {
        final ref = encodeCellRC(r, c);
        if (cell.F!.startsWith(ref)) {
          final fr = decodeRange(cell.F!);
          ct['table:number-matrix-columns-spanned'] = '${fr.e.c - fr.s.c + 1}';
          ct['table:number-matrix-rows-spanned'] = '${fr.e.r - fr.s.r + 1}';
        }
      }
    }
    String textp;
    switch (cell.t) {
      case CellType.b:
        textp = cell.v == true ? 'TRUE' : 'FALSE';
        ct['office:value-type'] = 'boolean';
        ct['office:boolean-value'] = cell.v == true ? 'true' : 'false';
      case CellType.n:
        final v = (cell.v as num?) ?? 0;
        if (!v.isFinite) {
          if (v.isNaN) {
            textp = '#NUM!';
            ct['table:formula'] = 'of:=#NUM!';
          } else {
            textp = '#DIV/0!';
            ct['table:formula'] = 'of:=${v < 0 ? '-' : ''}1/0';
          }
          ct['office:string-value'] = '';
          ct['office:value-type'] = 'string';
          ct['calcext:value-type'] = 'error';
        } else {
          textp = cell.w ?? jsNumberToString(v);
          ct['office:value-type'] = 'float';
          ct['office:value'] = jsNumberToString(v);
        }
      case CellType.s:
        textp = cell.v?.toString() ?? '';
        ct['office:value-type'] = 'string';
      case CellType.d:
        final d = cell.v is DateTime ? cell.v as DateTime : numdate(cell.v as num, date1904: date1904);
        final iso = _isoDate(d);
        textp = cell.w ?? iso;
        ct['office:value-type'] = 'date';
        ct['office:date-value'] = iso;
        ct['table:style-name'] = 'ce1';
      case CellType.e:
        final err = cell.w ?? errorCodes[cell.v] ?? '#N/A';
        textp = err;
        ct['table:formula'] ??= err == '#N/A' ? 'of:=NA()' : 'of:=$err';
        ct['office:string-value'] = '';
        ct['office:value-type'] = 'string';
        ct['calcext:value-type'] = 'error';
      case CellType.z:
        if (cell.c == null && ct.isEmpty) {
          _emit(ct, null);
          return;
        }
        textp = '';
    }
    var textP = textp.isEmpty ? '' : writeTextP(textp);
    final target = cell.l?.target;
    if (target != null) {
      var tgt = target.startsWith('#') ? '#${csfToOds3D(target.substring(1))}' : target;
      if (!tgt.startsWith('#') && !RegExp(r'^\w+:').hasMatch(tgt)) tgt = '../$tgt';
      textP = '<text:a xlink:href="${escapeXmlAttr(tgt)}">$textP</text:a>';
    }
    final z = cell.z;
    if (z != null && nfs[z] != null) ct['table:style-name'] = 'ce${nfs[z]!.substring(1)}';
    final payload = StringBuffer();
    final comments = cell.c;
    if (comments != null && comments.isNotEmpty) {
      payload.write('<office:annotation${cell.commentsHidden ? '' : ' office:display="true"'}>');
      final author = comments.firstWhere((x) => x.a != null, orElse: () => comments.first).a;
      if (author != null) payload.write('<dc:creator>${escapeXmlText(author)}</dc:creator>');
      for (final cm in comments) {
        payload.write('<text:p>${writeTextP(cm.t)}</text:p>');
      }
      payload.write('</office:annotation>');
    }
    if (cell.t != CellType.z) payload.write('<text:p>$textP</text:p>');
    _emit(ct, payload.toString());
  }

  void _emit(Map<String, String> ct, String? payload) {
    o.write('<table:table-cell');
    ct.forEach((k, v) {
      o.write(' $k="${escapeXmlAttr(v)}"');
    });
    if (payload == null || payload.isEmpty) {
      o.write('/>');
    } else {
      o.write('>');
      o.write(payload);
      o.write('</table:table-cell>');
    }
  }

  static String _isoDate(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = d.millisecond;
    return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}T'
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}${ms > 0 ? '.${ms.toString().padLeft(3, '0')}' : ''}';
  }
}

/// `content.xml` (ou o FODS inteiro com [fods]).
String writeOdsContent(WorkBook wb, {bool fods = false}) => _OdsWriter(wb, fods).write();

const String _manifestXml = '$_xmlHeader<manifest:manifest'
    ' xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">'
    '<manifest:file-entry manifest:full-path="/" manifest:version="1.2"'
    ' manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/>'
    '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="manifest.rdf" manifest:media-type="application/rdf+xml"/>'
    '</manifest:manifest>';

const String _manifestRdf = '$_xmlHeader<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
    '<rdf:Description rdf:about="content.xml"><rdf:type rdf:resource="http://docs.oasis-open.org/ns/office/1.2/meta/odf#ContentFile"/></rdf:Description>'
    '<rdf:Description rdf:about="styles.xml"><rdf:type rdf:resource="http://docs.oasis-open.org/ns/office/1.2/meta/odf#StylesFile"/></rdf:Description>'
    '<rdf:Description rdf:about="meta.xml"><rdf:type rdf:resource="http://docs.oasis-open.org/ns/office/1.2/meta/odf#MetadataFile"/></rdf:Description>'
    '<rdf:Description rdf:about=""><ns0:hasPart xmlns:ns0="http://docs.oasis-open.org/ns/office/1.2/meta/pkg#" rdf:resource="content.xml"/></rdf:Description>'
    '<rdf:Description rdf:about=""><ns0:hasPart xmlns:ns0="http://docs.oasis-open.org/ns/office/1.2/meta/pkg#" rdf:resource="styles.xml"/></rdf:Description>'
    '<rdf:Description rdf:about=""><ns0:hasPart xmlns:ns0="http://docs.oasis-open.org/ns/office/1.2/meta/pkg#" rdf:resource="meta.xml"/></rdf:Description>'
    '<rdf:Description rdf:about=""><rdf:type rdf:resource="http://docs.oasis-open.org/ns/office/1.2/meta/pkg#Document"/></rdf:Description>'
    '</rdf:RDF>';

/// ODS zipado.
Uint8List writeOds(WorkBook wb, WriteOptions opts) {
  final z = ZipWriter();
  z.addString('mimetype', 'application/vnd.oasis.opendocument.spreadsheet', compress: false);
  final level = opts.compressionLevel;
  final compress = opts.compression;
  z.addString('content.xml', writeOdsContent(wb), compress: compress, level: level);
  z.addString('styles.xml', _stylesXml, compress: compress, level: level);
  z.addString('meta.xml', writeOdsMeta(wb.props), compress: compress, level: level);
  z.addString('manifest.rdf', _manifestRdf, compress: compress, level: level);
  z.addString('META-INF/manifest.xml', _manifestXml, compress: compress, level: level);
  return z.finish();
}
