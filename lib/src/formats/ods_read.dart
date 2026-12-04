/// Reading of OpenDocument Spreadsheet (zipped ODS and flat XML FODS),
/// ported from SheetJS `bits/80_parseods.js`.
///
/// The content is read in a single loop over the tags ([XmlScanner]), without
/// building a tree. Empty repeated rows and columns (`number-rows-repeated`,
/// common with 1,048,576 rows) are not expanded.
library;

import 'dart:typed_data';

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
import 'ods_formula.dart';
import 'props.dart';

/// Reads an ODS file from an already opened ZIP.
WorkBook parseOds(ZipArchive zip, ReadOptions opts) {
  final stylesEntry = zip.find('styles.xml');
  final nfm = <String, String>{};
  if (stylesEntry != null) parseOdsNumberStyles(stylesEntry.text, nfm);
  final content = zip.find('content.xml');
  if (content == null) throw const FormatException('ODS sem content.xml');
  final WorkBook wb;
  if (opts.bookProps) {
    wb = WorkBook();
  } else {
    wb = parseOdsContent(content.text, opts, nfm);
  }
  final meta = zip.find('meta.xml');
  if (meta != null) wb.props = parseOdsMeta(meta.text);
  wb.bookType = 'ods';
  return wb;
}

/// Reads a FODS file (ODS in a single XML).
WorkBook parseFods(String xml, ReadOptions opts) {
  final wb = parseOdsContent(xml, opts, <String, String>{});
  final i = xml.indexOf('<office:meta');
  if (i >= 0) {
    final j = xml.indexOf('</office:meta>', i);
    if (j > 0) wb.props = parseOdsMeta(xml.substring(i, j + 14));
  }
  wb.bookType = 'fods';
  return wb;
}

/// Reads the number formats (`number:*-style`) from [xml] into [map], like
/// `parse_ods_styles`: style name → format in Excel notation.
Map<String, String> parseOdsNumberStyles(String xml, Map<String, String> map) {
  final sc = XmlScanner(xml);
  var nf = StringBuffer();
  Map<String, String>? nfTag;
  var nfTagName = '';
  var tidx = -1, etpos = 0;
  while (sc.next()) {
    final local = sc.localName;
    switch (local) {
      case 'number-style':
      case 'currency-style':
      case 'percentage-style':
      case 'date-style':
      case 'time-style':
      case 'text-style':
        if (sc.isEnd) {
          var s = nf.toString();
          if (nfTag != null && nfTag['truncate-on-overflow'] == 'false') {
            s = _bracketElapsed(s);
          }
          if (nfTag != null && nfTag['name'] != null) map[nfTag['name']!] = s;
          nf = StringBuffer();
        } else if (sc.isStart) {
          nf = StringBuffer();
          nfTag = sc.attrs(local: true);
          nfTagName = local;
        }
      case 'boolean-style':
        if (sc.isEnd) {
          if (nfTag != null && nfTag['name'] != null) map[nfTag['name']!] = 'General';
          nf = StringBuffer();
        } else if (sc.isStart) {
          nf = StringBuffer();
          nfTag = sc.attrs(local: true);
          nfTagName = local;
        }
      case 'boolean':
        nf.write('General');
      case 'text':
        if (sc.isEnd) {
          final payload = sc.textSince(tidx);
          if (payload == '%' && nfTagName == 'percentage-style') {
            nf.write('%');
          } else {
            nf.write('"${payload.replaceAll('"', '""')}"');
          }
        } else if (sc.isStart) {
          tidx = sc.tagEnd;
        }
      case 'day':
        nf.write(switch (sc.attrLocal('style')) { 'short' => 'd', _ => 'dd' });
      case 'day-of-week':
        nf.write(switch (sc.attrLocal('style')) { 'long' => 'dddd', _ => 'ddd' });
      case 'era':
        nf.write(switch (sc.attrLocal('style')) { 'short' => 'ee', _ => 'eeee' });
      case 'hours':
        nf.write(switch (sc.attrLocal('style')) { 'short' => 'h', _ => 'hh' });
      case 'minutes':
        nf.write(switch (sc.attrLocal('style')) { 'short' => 'm', _ => 'mm' });
      case 'month':
        if (parseXmlBool(sc.attrLocal('textual'))) nf.write('mm');
        nf.write(switch (sc.attrLocal('style')) { 'long' => 'mm', _ => 'm' });
      case 'seconds':
        nf.write(switch (sc.attrLocal('style')) { 'short' => 's', _ => 'ss' });
        final dp = int.tryParse(sc.attrLocal('decimal-places') ?? '') ?? 0;
        if (dp > 0) nf.write('.${'0' * dp}');
      case 'year':
        nf.write(switch (sc.attrLocal('style')) { 'long' => 'yyyy', _ => 'yy' });
      case 'am-pm':
        nf.write('AM/PM');
      case 'fill-character':
        if (sc.isEnd) {
          nf.write('"${sc.textSince(tidx).replaceAll('"', '""')}"*');
        } else if (sc.isStart) {
          tidx = sc.tagEnd;
        }
      case 'scientific-number':
        if (sc.isEnd) break;
        final y = sc.attrs(local: true);
        final minDp = int.tryParse(y['min-decimal-places'] ?? '') ?? 0;
        final dp = int.tryParse(y['decimal-places'] ?? '') ?? 0;
        final minExp = int.tryParse(y['min-exponent-digits'] ?? '') ?? 0;
        nf.write('0.');
        nf.write('0' * (minDp != 0 ? minDp : (dp != 0 ? dp : 2)));
        final extra = dp - minDp;
        if (extra > 0) nf.write('?' * extra);
        nf.write('E');
        if (parseXmlBool(y['forced-exponent-sign'])) nf.write('+');
        nf.write('0' * (minExp != 0 ? minExp : 2));
      case 'fraction':
        if (sc.isEnd) break;
        final y = sc.attrs(local: true);
        final minInt = int.tryParse(y['min-integer-digits'] ?? '') ?? 0;
        nf.write(minInt == 0 ? '#' : '0' * minInt);
        nf.write(' ');
        nf.write('?' * ((int.tryParse(y['min-numerator-digits'] ?? '') ?? 0) == 0
            ? 1
            : int.parse(y['min-numerator-digits']!)));
        nf.write('/');
        final den = int.tryParse(y['denominator-value'] ?? '') ?? 0;
        if (den != 0) {
          nf.write(y['denominator-value']);
        } else {
          final md = int.tryParse(y['min-denominator-digits'] ?? '') ?? 0;
          nf.write('?' * (md == 0 ? 1 : md));
        }
      case 'currency-symbol':
        if (sc.isEnd) {
          nf.write('"${sc.textSince(tidx).replaceAll('"', '""')}"');
        } else if (sc.isStart) {
          tidx = sc.tagEnd;
        } else {
          nf.write(r'$');
        }
      case 'text-properties':
        final color = (sc.attrLocal('color') ?? '').toLowerCase().replaceAll('#', '');
        if (color == 'ff0000' || color == 'red') {
          final s = nf.toString();
          nf = StringBuffer('[Red]$s');
        }
      case 'text-content':
        nf.write('@');
      case 'map':
        final cond = sc.attrLocal('condition');
        if (cond == 'value()>=0') {
          final s = nf.toString();
          nf = StringBuffer('${map[sc.attrLocal('apply-style-name')]};$s');
        }
      case 'number':
        if (sc.isEnd) break;
        final y = sc.attrs(local: true);
        final minInt = int.tryParse(y['min-integer-digits'] ?? '') ?? 0;
        var t = '0' * (minInt == 0 ? 1 : minInt);
        if (parseXmlBool(y['grouping'])) {
          t = _commaify('#' * (4 - t.length < 0 ? 0 : 4 - t.length) + t);
        }
        final minDp = int.tryParse(y['min-decimal-places'] ?? '') ?? 0;
        final dp = int.tryParse(y['decimal-places'] ?? '') ?? 0;
        if (minDp != 0 || dp != 0) t += '.';
        if (minDp != 0) t += '0' * minDp;
        if (dp - minDp > 0) t += '0' * (dp - minDp);
        nf.write(t);
      case 'embedded-text':
        if (sc.isEnd) {
          final text = '"${sc.textSince(tidx).replaceAll('"', '""')}"';
          final s = nf.toString();
          if (etpos == 0) {
            nf.write(text);
          } else {
            final cut = s.length + etpos < 0 ? 0 : s.length + etpos;
            nf = StringBuffer(s.substring(0, cut) + text + s.substring(cut));
          }
        } else if (sc.isStart) {
          tidx = sc.tagEnd;
          etpos = -(int.tryParse(sc.attrLocal('position') ?? '') ?? 0);
        }
    }
  }
  return map;
}

String _bracketElapsed(String s) {
  for (final ch in const ['h', 'm', 's']) {
    final m = RegExp('$ch+').firstMatch(s);
    if (m != null) return s.replaceFirst(m.group(0)!, '[${m.group(0)}]', m.start);
  }
  return s;
}

String _commaify(String s) {
  const w = 3;
  if (s.length <= w) return s;
  var j = s.length % w;
  final o = StringBuffer(s.substring(0, j));
  for (; j != s.length; j += w) {
    if (o.isNotEmpty) o.write(',');
    o.write(s.substring(j, j + w));
  }
  return o.toString();
}

/// Whitespace as defined by JS `String.prototype.trim` (includes NBSP and BOM).
bool _isJsSpace(int c) =>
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

/// Text of a `<text:p>` (`parse_text_p`): normalizes spaces and converts
/// `<text:s/>`, `<text:tab/>` and `<text:line-break/>`.
String parseTextP(String src, int start, int end) {
  // 1) \t\r\n → espaço, trim, colapsa espaços (como o SheetJS, antes de
  //    expandir <text:s/>).
  final norm = StringBuffer();
  var i = start;
  while (i < end) {
    if (!_isJsSpace(src.codeUnitAt(i))) break;
    i++;
  }
  var e = end;
  while (e > i) {
    if (!_isJsSpace(src.codeUnitAt(e - 1))) break;
    e--;
  }
  var hasTag = false;
  var prevSpace = false;
  for (var k = i; k < e; k++) {
    var c = src.codeUnitAt(k);
    if (c == 9 || c == 10 || c == 13) c = 32;
    if (c == 32) {
      if (prevSpace) continue;
      prevSpace = true;
    } else {
      prevSpace = false;
    }
    if (c == 60) hasTag = true;
    norm.writeCharCode(c);
  }
  final s = norm.toString();
  if (!hasTag) return unescapeXml(s);
  // 2) tags especiais e remoção das demais.
  final out = StringBuffer();
  var k = 0;
  while (k < s.length) {
    final lt = s.indexOf('<', k);
    if (lt < 0) {
      out.write(s.substring(k));
      break;
    }
    if (lt > k) out.write(s.substring(k, lt));
    final gt = s.indexOf('>', lt);
    if (gt < 0) break;
    final tag = s.substring(lt, gt + 1);
    if (tag == '<text:s/>' || tag == '<text:s />') {
      out.write(' ');
    } else if (tag.startsWith('<text:s ')) {
      final m = RegExp(r'text:c="(\d+)"').firstMatch(tag);
      out.write(' ' * (m == null ? 1 : int.parse(m.group(1)!)));
    } else if (tag.startsWith('<text:tab') && tag.endsWith('/>')) {
      out.write('\t');
    } else if (tag.startsWith('<text:line-break')) {
      out.write('\n');
    }
    k = gt + 1;
  }
  return unescapeXml(out.toString());
}

class _OdsParser {
  final String str;
  final ReadOptions opts;
  final Map<String, String> nfm;
  final XmlScanner sc;

  _OdsParser(this.str, this.opts, this.nfm) : sc = XmlScanner(str);

  final Map<String, String> styles = {};
  final Map<String, bool> tableHidden = {};
  final List<String> sheetNames = [];
  final Map<String, WorkSheet> sheets = {};
  final List<SheetProps> sheetProps = [];
  final List<DefinedName> names = [];
  bool date1904 = false;
  final List<(CellRange, String)> arrayf = [];
  final List<String> state = [];

  WorkBook parse() {
    var sheetIndex = -1;
    WorkSheet ws = WorkSheet();
    String sheetName = '';
    String? sheetStyle;
    var wantSheet = true;
    var intable = false;
    var R = -1, C = -1;
    var sr = 10000000, sc0 = 10000000, er = 0, ec = 0;
    var rowOl = 0;
    var rowpeat = 1, colpeat = 1;
    List<RowInfo?> rowinfo = [];
    List<CellRange> merges = [];

    // célula atual
    Cell? q;
    String? qFormulaRaw;
    var cellRepeat = 1;
    var textp = '';
    var textpidx = 0;
    var hasStringValue = false;
    var isErrorType = false;
    Hyperlink? atag;
    List<CellComment> comments = [];
    var commentsHidden = false;
    CellComment? comment;
    var oldTextp = '';
    var oldTextpidx = 0;
    var creator = '';
    var creatoridx = 0;
    var textpStart = 0;
    var numberStyleStart = -1;
    var annotDisplay = false;

    final cellFormula = opts.cellFormula;
    final sheetRows = opts.sheetRows;

    void storeCell(Cell cell, int r, int c) {
      final data = ws.data;
      while (data.length <= r) {
        data.add(null);
      }
      final row = data[r] ??= <Cell?>[];
      if (row.length <= c) row.length = c + 1;
      row[c] = cell;
    }

    while (sc.next()) {
      final local = sc.localName;
      switch (local) {
        case 'table':
          if (!sc.nameIs('table:table') && !sc.nameIs('table')) break;
          if (sc.isEnd) {
            if (!wantSheet) {
              intable = false;
              break;
            }
            if (ec >= sc0 && er >= sr) {
              ws.ref = CellRange.fromBounds(sr, sc0, er, ec);
            } else {
              ws.ref = CellRange.fromBounds(0, 0, 0, 0);
            }
            if (sheetRows > 0 && sheetRows <= er) {
              ws.fullref = ws.ref!.copy();
              ws.ref!.e.r = sheetRows - 1;
            }
            if (merges.isNotEmpty) ws.merges = merges;
            if (rowinfo.isNotEmpty) ws.rows = rowinfo;
            sheets[sheetName] = ws;
            intable = false;
          } else if (sc.isStart) {
            sheetIndex++;
            sheetName = sc.attr('table:name') ?? sc.attrLocal('name') ?? 'Sheet${sheetIndex + 1}';
            sheetStyle = sc.attr('table:style-name');
            sheetNames.add(sheetName);
            sheetProps.add(SheetProps(hidden: (sheetStyle != null && tableHidden[sheetStyle] == true) ? 1 : 0));
            wantSheet = !opts.bookSheets && opts.wantsSheet(sheetIndex, sheetName);
            if (!wantSheet) {
              // pula a tabela inteira; nomes locais dentro dela se perdem,
              // como acontece no SheetJS com bookSheets.
              sc.skipElement();
              break;
            }
            R = C = -1;
            sr = sc0 = 10000000;
            er = ec = 0;
            ws = WorkSheet();
            merges = [];
            rowinfo = [];
            arrayf.clear();
            intable = true;
          }

        case 'table-row-group':
          if (sc.isEnd) {
            rowOl--;
          } else if (sc.isStart) {
            rowOl++;
          }

        case 'table-row':
          if (sc.isEnd) {
            R += rowpeat;
            rowpeat = 1;
            break;
          }
          if (R == -1) R = 0;
          rowpeat = int.tryParse(sc.attr('table:number-rows-repeated') ?? '') ?? 1;
          if (rowpeat < 1) rowpeat = 1;
          if (rowpeat < 10 && rowOl > 0) {
            for (var i = 0; i < rowpeat; ++i) {
              while (rowinfo.length <= R + i) {
                rowinfo.add(null);
              }
              rowinfo[R + i] = RowInfo(level: rowOl);
            }
          }
          C = -1;
          if (sc.isEmpty) {
            R += rowpeat;
            rowpeat = 1;
          }

        case 'covered-table-cell':
          if (!sc.isEnd) {
            ++C;
            colpeat = int.tryParse(sc.attr('table:number-columns-repeated') ?? '') ?? 1;
            if (colpeat < 1) colpeat = 1;
            if (opts.sheetStubs) {
              while (colpeat-- > 0) {
                storeCell(Cell(CellType.z), R, C);
                ++C;
              }
              --C;
            } else {
              C += colpeat - 1;
            }
          }
          textp = '';

        case 'table-cell':
          if (sc.isEmpty) {
            ++C;
            colpeat = int.tryParse(sc.attr('table:number-columns-repeated') ?? '') ?? 1;
            if (colpeat < 1) colpeat = 1;
            // Desvio: o SheetJS ignora a mesclagem de uma célula autofechada,
            // que é como o LibreOffice grava a mesclagem de células vazias.
            final ers = sc.attr('table:number-rows-spanned');
            final ecs = sc.attr('table:number-columns-spanned');
            if (ers != null || ecs != null) {
              final mR = int.tryParse(ers ?? '1') ?? 1;
              final mC = int.tryParse(ecs ?? '1') ?? 1;
              if (mR * mC > 1) merges.add(CellRange.fromBounds(R, C, R + mR - 1, C + mC - 1));
            }
            final vt = sc.attr('office:value-type');
            if (vt == 'string') {
              final cell = Cell(CellType.s, sc.attr('office:string-value') ?? '');
              final f = sc.attr('table:formula');
              if (f != null && cellFormula) cell.f = odsToCsfFormula(f);
              final st = sc.attr('table:style-name');
              if (st != null && styles[st] != null) cell.z = styles[st];
              if (!(sheetRows > 0 && sheetRows <= R)) storeCell(cell, R, C);
            } else if (vt != null && vt != 'string') {
              // célula vazia com tipo (rara): trata como a forma longa.
              final cell = _typedCell(vt);
              if (cell != null) {
                final f = sc.attr('table:formula');
                if (f != null && cellFormula) cell.f = odsToCsfFormula(f);
                final st = sc.attr('table:style-name');
                if (st != null && styles[st] != null) cell.z ??= styles[st];
                if (!(sheetRows > 0 && sheetRows <= R)) {
                  for (var k = 0; k < colpeat; k++) {
                    storeCell(k == 0 ? cell : cell.copy(), R, C + k);
                  }
                  if (C + colpeat - 1 > ec) ec = C + colpeat - 1;
                  if (C < sc0) sc0 = C;
                  if (R < sr) sr = R;
                  if (R + rowpeat - 1 > er) er = R + rowpeat - 1;
                }
              }
            }
            C += colpeat - 1;
          } else if (sc.isStart) {
            ++C;
            textp = '';
            textpidx = 0;
            colpeat = 1;
            final rptR = R + rowpeat - 1;
            if (C > ec) ec = C;
            if (C < sc0) sc0 = C;
            if (R < sr) sr = R;
            if (rptR > er) er = rptR;
            comments = [];
            commentsHidden = false;
            comment = null;
            atag = null;
            final vt = sc.attr('office:value-type');
            isErrorType = sc.attr('calcext:value-type') == 'error';
            final st = sc.attr('table:style-name');
            final stringValue = sc.attr('office:string-value');
            // como `!ctag['string-value']` no SheetJS: vazio conta como ausente
            hasStringValue = stringValue != null && stringValue.isNotEmpty;
            qFormulaRaw = sc.attr('table:formula');
            cellRepeat = int.tryParse(sc.attr('table:number-columns-repeated') ?? '') ?? 1;
            if (cellRepeat < 1) cellRepeat = 1;
            q = Cell(CellType.s);
            final z = st == null ? null : styles[st];
            if (z != null) q.z = z;
            if (cellFormula) {
              final mR = int.tryParse(sc.attr('table:number-matrix-rows-spanned') ?? '') ?? 0;
              final mC = int.tryParse(sc.attr('table:number-matrix-columns-spanned') ?? '') ?? 0;
              if (mR > 0 && mC > 0) {
                final mrange = CellRange.fromBounds(R, C, R + mR - 1, C + mC - 1);
                q.F = encodeRange(mrange);
                arrayf.add((mrange, q.F!));
              }
              if (qFormulaRaw != null) {
                q.f = odsToCsfFormula(qFormulaRaw);
              } else {
                for (final (rng, f) in arrayf) {
                  if (rng.contains(R, C)) q.F = f;
                }
              }
            }
            final rs = sc.attr('table:number-rows-spanned');
            final cs = sc.attr('table:number-columns-spanned');
            if (rs != null || cs != null) {
              final mR = int.tryParse(rs ?? '1') ?? 1;
              final mC = int.tryParse(cs ?? '1') ?? 1;
              if (mR * mC > 1) merges.add(CellRange.fromBounds(R, C, R + mR - 1, C + mC - 1));
            }
            switch (vt) {
              case 'boolean':
                q.t = CellType.b;
                final bv = sc.attr('office:boolean-value');
                q.v = parseXmlBool(bv) || (num.tryParse(bv ?? '') ?? 0) >= 1;
              case 'float':
              case 'percentage':
              case 'currency':
                q.t = CellType.n;
                q.v = _parseNum(sc.attr('office:value'));
                if (vt == 'float' && opts.cellDates && q.z != null && SSF.isDate(q.z!)) {
                  q.v = numdate((q.v as num) + (date1904 ? 1462 : 0));
                  q.t = CellType.d;
                }
              case 'date':
                final dv = sc.attr('office:date-value') ?? '';
                final d = parseIsoDate(dv);
                if (d == null) {
                  q.t = CellType.s;
                  textp = dv;
                } else if (opts.cellDates) {
                  q.t = CellType.d;
                  q.v = d;
                } else {
                  q.t = CellType.n;
                  q.v = _clean(datenum(d, date1904: date1904));
                }
                q.z ??= 'm/d/yy';
              case 'time':
                final secs = parseIsoDuration(sc.attr('office:time-value') ?? '') ?? 0;
                q.t = CellType.n;
                q.v = _clean(secs / 86400);
                if (opts.cellDates) {
                  q.v = numdate(q.v as num);
                  q.t = CellType.d;
                }
                q.z ??= 'HH:MM:SS';
              case null:
              case 'string':
              case 'text':
                q.t = CellType.s;
                if (stringValue != null) textp = stringValue;
              default:
                throw FormatException('Tipo de valor ODS não suportado: $vt');
            }
          } else {
            // </table:table-cell>
            final cell = q;
            if (cell == null) break;
            var isStub = false;
            if (isErrorType && errorValues[textp] != null) {
              cell.t = CellType.e;
              cell.w = textp;
              cell.v = errorValues[textp];
            }
            if (cell.t == CellType.s) {
              cell.v = textp;
              isStub = textpidx == 0 && !hasStringValue;
            }
            if (atag != null) cell.l = atag;
            if (comments.isNotEmpty) {
              cell.c = comments;
              cell.commentsHidden = commentsHidden;
              comments = [];
            }
            if (textp.isNotEmpty && opts.cellText && cell.t != CellType.e) cell.w = textp;
            if (isStub) {
              cell.t = CellType.z;
              cell.v = null;
            }
            if (!isStub || opts.sheetStubs) {
              if (!(sheetRows > 0 && sheetRows <= R)) {
                for (var rpt = 0; rpt < rowpeat; ++rpt) {
                  storeCell(rpt == 0 ? cell : cell.copy(), R + rpt, C);
                  for (var k = 1; k < cellRepeat; k++) {
                    storeCell(cell.copy(), R + rpt, C + k);
                  }
                  if (ec <= C) ec = C;
                }
              }
            }
            C += cellRepeat - 1;
            q = null;
            textp = '';
            atag = null;
          }

        case 'document':
        case 'document-content':
        case 'spreadsheet':
        case 'scripts':
        case 'styles':
        case 'font-face-decls':
        case 'master-styles':
        case 'body':
          if (sc.isEnd) {
            if (state.isNotEmpty) state.removeLast();
          } else if (sc.isStart) {
            state.add(local);
          }

        case 'annotation':
          if (sc.isEnd) {
            if (state.isNotEmpty) state.removeLast();
            final cm = comment ?? CellComment('');
            cm.t = textp;
            cm.a = creator;
            comments.add(cm);
            if (!annotDisplay) commentsHidden = true;
            textp = oldTextp;
            textpidx = oldTextpidx;
            comment = null;
          } else if (sc.isStart) {
            state.add(local);
            annotDisplay = parseXmlBool(sc.attr('office:display'));
            oldTextp = textp;
            oldTextpidx = textpidx;
            textp = '';
            textpidx = 0;
            comment = CellComment('');
          }
          creator = '';
          creatoridx = 0;

        case 'creator':
          if (sc.isEnd) {
            creator = sc.textSince(creatoridx);
          } else if (sc.isStart) {
            creatoridx = sc.tagEnd;
          }

        case 'meta':
        case 'settings':
        case 'config-item-set':
        case 'config-item-map-indexed':
        case 'config-item-map-entry':
        case 'config-item-map-named':
        case 'shapes':
        case 'frame':
        case 'text-box':
        case 'image':
        case 'data-pilot-tables':
        case 'list-style':
        case 'form':
        case 'dde-links':
        case 'event-listeners':
        case 'chart':
          if (sc.isEnd) {
            if (state.isNotEmpty) state.removeLast();
          } else if (sc.isStart) {
            state.add(local);
          }
          textp = '';
          textpidx = 0;

        case 'text-style':
        case 'boolean-style':
        case 'number-style':
        case 'currency-style':
        case 'percentage-style':
        case 'date-style':
        case 'time-style':
          if (sc.isEnd) {
            if (numberStyleStart >= 0) {
              parseOdsNumberStyles(str.substring(numberStyleStart, sc.tagEnd), nfm);
              numberStyleStart = -1;
            }
          } else if (sc.isStart) {
            numberStyleStart = sc.tagStart;
          }

        case 'style':
          if (!sc.opens || !sc.nameIs('style:style')) break;
          final family = sc.attr('style:family');
          final name = sc.attr('style:name');
          if (name == null) break;
          if (family == 'table-cell') {
            final ds = sc.attr('style:data-style-name');
            if (ds != null && nfm[ds] != null) styles[name] = nfm[ds]!;
          } else if (family == 'table') {
            _lastTableStyle = name;
          }

        case 'table-properties':
          final display = sc.attr('table:display');
          if (_lastTableStyle != null && display != null) {
            tableHidden[_lastTableStyle!] = !parseXmlBool(display);
          }

        case 'named-range':
          if (sc.isEnd) break;
          final name = sc.attr('table:name');
          final addr = sc.attr('table:cell-range-address');
          if (name == null || addr == null) break;
          final (s, r) = odsToCsf3D(addr);
          names.add(DefinedName(name, '${_quoteSheetName(s)}!$r', sheet: intable ? sheetNames.length - 1 : null));

        case 'null-date':
          if (sc.attr('table:date-value') == '1904-01-01') date1904 = true;

        case 'p':
          if (!sc.nameIs('text:p') && !sc.nameIs('p')) break;
          if (state.isNotEmpty && state.last == 'master-styles') break;
          if (sc.isEnd) {
            if (!hasStringValue || q == null) {
              final ptp = parseTextP(str, textpStart, sc.tagStart);
              textp = textp.isNotEmpty ? '$textp\n$ptp' : ptp;
            }
          } else if (sc.isEmpty) {
            textp += '\n';
          } else {
            textpStart = sc.tagEnd;
            textpidx = sc.tagEnd;
          }

        case 'database-range':
          if (sc.isEnd) break;
          final target = sc.attr('table:target-range-address');
          if (target == null) break;
          final (s, r) = odsToCsf3D(target);
          final w = sheets[s];
          if (w != null) {
            try {
              w.autofilter = decodeRange(r.replaceAll(r'$', ''));
            } catch (_) {}
          } else {
            _pendingAutofilter.add((s, r));
          }

        case 'a':
          if (!sc.opens) break;
          final href = sc.attr('xlink:href');
          if (href == null) break;
          var target = href;
          if (target.startsWith('#') && target.contains('.')) {
            final (s, r) = odsToCsf3D(target.substring(1));
            target = '#${_quoteSheetName(s)}!$r';
          } else if (target.startsWith('../') || target.startsWith(r'..\')) {
            target = target.substring(3);
          }
          atag = Hyperlink(target, tooltip: sc.attr('office:title'));
      }
    }

    for (final (s, r) in _pendingAutofilter) {
      final w = sheets[s];
      if (w == null) continue;
      try {
        w.autofilter = decodeRange(r.replaceAll(r'$', ''));
      } catch (_) {}
    }

    final wb = WorkBook(
      sheetNames: sheetNames,
      sheets: opts.bookSheets ? {} : sheets,
      workbook: WorkbookInfo(names: names, sheets: sheetProps, props: WorkbookProps(date1904: date1904)),
    );
    return wb;
  }

  String? _lastTableStyle;
  final List<(String, String)> _pendingAutofilter = [];

  Cell? _typedCell(String vt) {
    switch (vt) {
      case 'float':
      case 'percentage':
      case 'currency':
        final v = _parseNum(sc.attr('office:value'));
        return Cell(CellType.n, v);
      case 'boolean':
        return Cell(CellType.b, parseXmlBool(sc.attr('office:boolean-value')));
      case 'date':
        final d = parseIsoDate(sc.attr('office:date-value') ?? '');
        if (d == null) return null;
        return opts.cellDates
            ? (Cell(CellType.d, d)..z = 'm/d/yy')
            : (Cell(CellType.n, _clean(datenum(d, date1904: date1904)))..z = 'm/d/yy');
      case 'time':
        final secs = parseIsoDuration(sc.attr('office:time-value') ?? '') ?? 0;
        return Cell(CellType.n, _clean(secs / 86400))..z = 'HH:MM:SS';
    }
    return null;
  }
}

String _quoteSheetName(String s) {
  if (s.isEmpty) return s;
  if (RegExp(r'^[A-Za-z_À-￿][\wÀ-￿]*$').hasMatch(s)) return s;
  return "'${s.replaceAll("'", "''")}'";
}

num _parseNum(String? s) {
  if (s == null) return double.nan;
  final i = int.tryParse(s);
  if (i != null) return i;
  return double.tryParse(s) ?? double.nan;
}

/// Integers represented as double become `int` (as in JS, where there is no
/// difference).
num _clean(num v) {
  if (v is double && v == v.truncateToDouble() && v.abs() < 9007199254740992) return v.toInt();
  return v;
}

/// Reads `content.xml` (or a FODS file) and returns the workbook.
WorkBook parseOdsContent(String xml, ReadOptions opts, Map<String, String> nfm) =>
    _OdsParser(xml, opts, nfm).parse();

/// Decodes the UTF-8 bytes of a FODS file.
String decodeFods(Uint8List bytes) => utf8DecodeBom(bytes);
