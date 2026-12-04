/// Leitura de tabelas HTML, portada de `html_to_sheet` (`bits/79_html.js`).
/// Cada `<table>` vira uma planilha. Os atributos `data-t`, `data-v`, `data-z`
/// e `data-f` gravados por `sheetToHtml` são respeitados.
library;

import '../model/address.dart';
import '../model/cell.dart';
import '../model/workbook.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';
import '../xml/escape.dart';
import 'csv.dart' show fuzzyDate, fuzzyNum;

final List<(RegExp, String)> _entities = [
  ('nbsp', ' '),
  ('middot', '·'),
  ('quot', '"'),
  ('apos', "'"),
  ('gt', '>'),
  ('lt', '<'),
  ('amp', '&'),
].map((e) => (RegExp('&${e.$1};', caseSensitive: false), e.$2)).toList();

/// `htmldecode`: texto de um trecho HTML.
String htmlDecode(String str) {
  var o = str
      .replaceFirst(RegExp(r'^[\t\n\r ]+'), '')
      .replaceFirstMapped(RegExp(r'(^|[^\t\n\r ])[\t\n\r ]+$'), (m) => m[1]!)
      .replaceAll(RegExp(r'>\s+'), '>')
      .replaceAllMapped(RegExp(r'\b\s+<'), (m) => '<')
      .replaceAll(RegExp(r'[\t\n\r ]+'), ' ')
      .replaceAll(RegExp(r'<\s*[bB][rR]\s*/?>'), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '');
  for (final (re, rep) in _entities) {
    o = o.replaceAll(re, rep);
  }
  // entidades numéricas
  if (o.contains('&#')) o = unescapeXml(o);
  return o;
}

Map<String, String> _attrs(String tag) {
  final m = <String, String>{};
  final re = RegExp(r'''([\w:-]+)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?''');
  final start = tag.indexOf(RegExp(r'\s'));
  if (start < 0) return m;
  for (final x in re.allMatches(tag.substring(start))) {
    m[x[1]!.toLowerCase()] = unescapeXml(x[2] ?? x[3] ?? x[4] ?? '');
  }
  return m;
}

/// Uma `<table>` → planilha.
WorkSheet htmlTableToSheet(String table, ReadOptions opts) {
  final ws = WorkSheet();
  final rows = table.split(RegExp(r'<tr[\s>]', caseSensitive: false));
  final range = CellRange.fromBounds(10000000, 10000000, 0, 0);
  final merges = <CellRange>[];
  var r = 0;
  for (var i = 0; i < rows.length; ++i) {
    final row = rows[i].trim();
    final hd = row.substring(0, row.length < 3 ? row.length : 3).toLowerCase();
    if (hd == '<t' || hd.startsWith('/')) {
      // linha sem <tr> antes
    } else if (!row.contains(RegExp(r'<t[dh]', caseSensitive: false))) {
      continue;
    }
    final cells = row.split(RegExp(r'</t[dh]>', caseSensitive: false));
    var c = 0;
    var any = false;
    for (final cellRaw in cells) {
      final cell = cellRaw.trim();
      final open = cell.indexOf(RegExp(r'<t[dh]', caseSensitive: false));
      if (open < 0) continue;
      any = true;
      final tagEnd = cell.indexOf('>', open);
      final tag = cell.substring(open, tagEnd < 0 ? cell.length : tagEnd);
      var m = tagEnd < 0 ? '' : cell.substring(tagEnd + 1);
      for (var mi = 0; mi < merges.length; ++mi) {
        final mg = merges[mi];
        if (mg.s.c == c && mg.s.r < r && r <= mg.e.r) {
          c = mg.e.c + 1;
          mi = -1;
        }
      }
      final a = _attrs(tag);
      final cs = int.tryParse(a['colspan'] ?? '') ?? 1;
      final rs = int.tryParse(a['rowspan'] ?? '') ?? 1;
      if (rs > 1 || cs > 1) merges.add(CellRange.fromBounds(r, c, r + rs - 1, c + cs - 1));
      final t = a['t'] ?? a['data-t'] ?? '';
      final dv = a['data-v'];
      m = htmlDecode(m);
      if (m.isEmpty && dv == null) {
        c += cs;
        continue;
      }
      if (range.s.r > r) range.s.r = r;
      if (range.e.r < r) range.e.r = r;
      if (range.s.c > c) range.s.c = c;
      if (range.e.c < c) range.e.c = c;
      Cell o;
      if (dv != null && t.isNotEmpty) {
        o = switch (t) {
          'n' => Cell(CellType.n, _clean(double.tryParse(dv) ?? double.nan)),
          'b' => Cell(CellType.b, dv == 'true' || dv == '1'),
          'd' => () {
              final d = parseIsoDate(dv);
              if (d == null) return Cell(CellType.s, m);
              return opts.cellDates ? Cell(CellType.d, d) : Cell(CellType.n, _clean(datenum(d)));
            }(),
          'e' => Cell(CellType.e, int.tryParse(dv) ?? errorValues[m] ?? 0x0F, m),
          'z' => Cell(CellType.z),
          _ => Cell(CellType.s, dv),
        };
      } else {
        o = Cell(CellType.s, m);
        if (opts.raw || m.trim().isEmpty || t == 's') {
          // texto
        } else if (m == 'TRUE') {
          o = Cell(CellType.b, true);
        } else if (m == 'FALSE') {
          o = Cell(CellType.b, false);
        } else if (!fuzzyNum(m).isNaN) {
          o = Cell(CellType.n, _clean(fuzzyNum(m)));
        } else {
          final d = fuzzyDate(m);
          if (d != null) {
            o = opts.cellDates ? Cell(CellType.d, d) : Cell(CellType.n, _clean(datenum(d)));
            o.z = opts.dateNF ?? SSF.getTable()[14];
          } else if (m.startsWith('#') && errorValues[m] != null) {
            o = Cell(CellType.e, errorValues[m], m);
          }
        }
      }
      if (a['data-z'] != null) o.z = a['data-z'];
      if (a['data-f'] != null && opts.cellFormula) o.f = a['data-f'];
      if (opts.cellText && o.t != CellType.z) o.w ??= m;
      final href = RegExp(r'''<a\s[^>]*href\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(cellRaw);
      if (href != null) o.l = Hyperlink(unescapeXml(href[1]!));
      if (!(opts.sheetRows > 0 && opts.sheetRows <= r)) ws.setCellAt(r, c, o, expandRef: false);
      c += cs;
    }
    if (any) ++r;
  }
  if (merges.isNotEmpty) ws.merges = merges;
  ws.ref = range.s.r <= range.e.r ? range : null;
  if (ws.ref == null && r > 0) ws.ref = CellRange.fromBounds(0, 0, 0, 0);
  return ws;
}

/// Documento HTML → pasta (uma planilha por `<table>`).
WorkBook htmlToWorkbook(String html, ReadOptions opts) {
  final wb = WorkBook();
  final re = RegExp(r'<table[\s>][\s\S]*?</table>', caseSensitive: false);
  var i = 0;
  for (final m in re.allMatches(html)) {
    i++;
    final name = 'Sheet$i';
    wb.sheetNames.add(name);
    wb.sheets[name] = htmlTableToSheet(m.group(0)!, opts);
    wb.workbook.sheets.add(SheetProps());
  }
  if (i == 0) throw const FormatException('HTML sem <table>');
  wb.bookType = 'html';
  return wb;
}

num _clean(num v) {
  if (v is double && v == v.truncateToDouble() && v.abs() < 9007199254740992) return v.toInt();
  return v;
}
