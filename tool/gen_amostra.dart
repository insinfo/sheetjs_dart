// Generates test/fixtures/amostra.ods and test/fixtures/dados.csv: sheets
// with fake data that reproduce what LibreOffice writes in practice.
//
// - repeated rows/columns, including the "million empty rows" at the end;
// - number styles: date, long-form date, time, currency with a conditional
//   map, percentage, boolean, number with 3 sections and text (@), including
//   dates in cells with a text style;
// - merged empty cells (self-closing anchor);
// - formulas (with a string, a reference to another sheet, a whole column,
//   an array, #REF!), errors (#DIV/0!, #N/A), merges and covered cells;
// - list validation, defined names, autofilter, row groups;
// - comments, links (external and internal), image, text box;
// - whitespace: <text:s/>, <text:tab/>, <text:line-break/>, several
//   paragraphs, leading NBSP, trailing spaces, entities and <text:span> runs;
// - hidden sheet.
//
// The data is intentionally Brazilian Portuguese and must stay byte-identical
// (the committed fixtures and SheetJS references depend on it).
// The output is deterministic (own PRNG and fixed dates).
// Usage: dart run tool/gen_amostra.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sheetjs_dart/src/zip/zip.dart';

// ---------------------------------------------------------------- random

int _seed = 0x5eed1234;

/// xorshift32: the same result on every platform.
int _next() {
  var x = _seed;
  x ^= (x << 13) & 0xffffffff;
  x ^= x >> 17;
  x ^= (x << 5) & 0xffffffff;
  return _seed = x & 0xffffffff;
}

int _int(int n) => _next() % n;
T _pick<T>(List<T> l) => l[_int(l.length)];
bool _chance(int pct) => _int(100) < pct;

// ---------------------------------------------------------------- data

const _firstNames = [
  'Ana', 'Bruno', 'Carla', 'Diego', 'Elisa', 'Fábio', 'Gabriela', 'Hélio', 'Íris', 'João', //
  'Lúcia', 'Marcos', 'Natália', 'Otávio', 'Paula', 'Renato', 'Sônia', 'Tiago', 'Úrsula', 'Vítor',
];
const _lastNames = [
  'Almeida', 'Barbosa', 'Cardoso', 'Duarte', 'Esteves', 'Ferreira', 'Gonçalves', 'Hartmann', //
  'Ishikawa', 'Junqueira', 'Lacerda', 'Monteiro', 'Nogueira', "O'Neill", 'Prado', 'Queiroz',
];
const _cities = [
  'Vila Aurora', 'Porto Celeste', 'Campo Ameno', 'Lagoa Serena', 'Monte Alvo', //
  'São Teodoro do Leste', 'Ribeira Funda', 'Água Branca do Sul', 'Conceição da Bruma',
];
const _products = [
  ('P-001', 'Caderno A4 200 folhas', 18.9), ('P-002', 'Caneta azul (caixa c/ 50)', 42.5),
  ('P-003', 'Grampeador & grampos', 35.0), ('P-004', 'Café 500 g', 21.75),
  ('P-005', 'Água mineral 1,5 L', 3.2), ('P-006', 'Papel sulfite "premium"', 29.99),
  ('P-007', 'Toner XL-200', 389.0), ('P-008', 'Cadeira <ergonômica>', 1249.0),
  ('P-009', 'Fita adesiva 12 mm × 30 m', 4.5), ('P-010', 'Pasta suspensa', 2.35),
];
const _statuses = ['Entregue', 'Em separação', 'Cancelado', 'Aguardando pagamento'];
const _discounts = [0.0, 0.0, 0.0, 0.05, 0.1, 0.125];

// ---------------------------------------------------------------- XML

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _p(String inner) => '<text:p>$inner</text:p>';

/// Plain text in `text:p`, with extra spaces as `<text:s/>`.
String _textP(String s) {
  final out = StringBuffer();
  for (final line in s.split('\n')) {
    final b = StringBuffer();
    var i = 0;
    while (i < line.length) {
      if (line[i] == ' ') {
        var n = 0;
        while (i + n < line.length && line[i + n] == ' ') {
          n++;
        }
        b.write(' ');
        if (n > 1) b.write(n == 2 ? '<text:s/>' : '<text:s text:c="${n - 1}"/>');
        i += n;
      } else {
        b.write(_esc(line[i]));
        i++;
      }
    }
    out.write(_p(b.toString()));
  }
  return out.toString();
}

String _two(int n) => n.toString().padLeft(2, '0');

String _isoDate(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String _mmddyy(DateTime d) => '${_two(d.month)}/${_two(d.day)}/${_two(d.year % 100)}';
String _ddmmyyyy(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year}';

const _months = [
  'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', //
  'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
];
String _longDate(DateTime d) => '${d.day} de ${_months[d.month - 1]} de ${d.year}';

/// pt-BR style number with [dec] decimal places and thousands separators.
String _ptNum(num v, int dec) {
  final neg = v < 0;
  final s = v.abs().toStringAsFixed(dec);
  final parts = s.split('.');
  final ip = parts[0];
  final g = StringBuffer();
  for (var i = 0; i < ip.length; i++) {
    if (i > 0 && (ip.length - i) % 3 == 0) g.write('.');
    g.write(ip[i]);
  }
  return '${neg ? '-' : ''}$g${dec > 0 ? ',${parts[1]}' : ''}';
}

String _brl(num v) => v < 0 ? '-R\$ ${_ptNum(-v, 2)}' : 'R\$ ${_ptNum(v, 2)}';

String _num(num v) {
  if (v is int || v == v.truncateToDouble()) return v.toInt().toString();
  return v.toString();
}

// cells
String _str(String s, {String? style, String? extra}) =>
    '<table:table-cell${style != null ? ' table:style-name="$style"' : ''}${extra ?? ''} office:value-type="string" calcext:value-type="string">${_textP(s)}</table:table-cell>';

String _float(num v, String text, {String? style, String? formula}) =>
    '<table:table-cell${style != null ? ' table:style-name="$style"' : ''}${formula != null ? ' table:formula="${_esc(formula)}"' : ''} office:value-type="float" office:value="${_num(v)}" calcext:value-type="float">${_p(_esc(text))}</table:table-cell>';

String _currency(num v, {String style = 'ce3', String? formula}) =>
    '<table:table-cell table:style-name="$style"${formula != null ? ' table:formula="${_esc(formula)}"' : ''} office:value-type="currency" office:currency="BRL" office:value="${_num(v)}" calcext:value-type="currency">${_p(_esc(_brl(v)))}</table:table-cell>';

String _percent(num v) =>
    '<table:table-cell table:style-name="ce4" office:value-type="percentage" office:value="${_num(v)}" calcext:value-type="percentage">${_p('${_ptNum(v * 100, 2)}%')}</table:table-cell>';

String _bool(bool v) =>
    '<table:table-cell table:style-name="ce5" office:value-type="boolean" office:boolean-value="$v" calcext:value-type="boolean">${_p(v ? 'VERDADEIRO' : 'FALSO')}</table:table-cell>';

String _date(DateTime d, {String style = 'ce1', String? text}) =>
    '<table:table-cell table:style-name="$style" office:value-type="date" office:date-value="${_isoDate(d)}" calcext:value-type="date">${_p(_esc(text ?? _mmddyy(d)))}</table:table-cell>';

String _time(int h, int m, {int s = 0, String style = 'ce2'}) =>
    '<table:table-cell table:style-name="$style" office:value-type="time" office:time-value="PT${_two(h)}H${_two(m)}M${_two(s)}S" calcext:value-type="time">${_p(style == 'ce10' ? '${_two(h)}:${_two(m)}:${_two(s)}' : '${_two(h)}:${_two(m)}')}</table:table-cell>';

String _error(String formula, String err) =>
    '<table:table-cell table:formula="${_esc(formula)}" office:value-type="string" office:string-value="" calcext:value-type="error">${_p(_esc(err))}</table:table-cell>';

String _empty([int n = 1, String? style]) =>
    '<table:table-cell${style != null ? ' table:style-name="$style"' : ''}${n > 1 ? ' table:number-columns-repeated="$n"' : ''}/>';

String _row(Iterable<String> cells, {String style = 'ro1', int repeat = 1}) =>
    '<table:table-row table:style-name="$style"${repeat > 1 ? ' table:number-rows-repeated="$repeat"' : ''}>${cells.join()}</table:table-row>';

const _maxRows = 1048576, _maxCols = 16384;

/// Empty rows up to the end of the sheet, as LibreOffice writes them.
String _tail(int rowsUsed, int colsUsed) =>
    _row([_empty(colsUsed)], repeat: _maxRows - rowsUsed - 1) + _row([_empty(colsUsed)]);

// ---------------------------------------------------------------- sheets

final _base = DateTime.utc(2026, 1, 5);

String _ordersSheet() {
  final b = StringBuffer();
  b.write('<table:table table:name="Pedidos" table:style-name="ta1">');
  b.write('<table:shapes>'
      '<draw:frame draw:z-index="0" draw:name="Logotipo" draw:style-name="gr1" draw:text-style-name="P1" '
      'svg:width="2.5cm" svg:height="2.5cm" svg:x="0.2cm" svg:y="0.1cm">'
      '<draw:image xlink:href="Pictures/logotipo.png" xlink:type="simple" xlink:show="embed" '
      'xlink:actuate="onLoad" draw:mime-type="image/png"><text:p/></draw:image></draw:frame>'
      '<draw:custom-shape draw:z-index="1" draw:name="Quadro de texto 1" draw:style-name="gr1" '
      'draw:text-style-name="P1" svg:width="7cm" svg:height="1.8cm" svg:x="20cm" svg:y="0.5cm">'
      '<text:p><text:span text:style-name="T1">Dados fictícios</text:span> — só para testes</text:p>'
      '<draw:enhanced-geometry svg:viewBox="0 0 21600 21600" draw:type="rectangle"/></draw:custom-shape>'
      '</table:shapes>');
  b.write('<table:table-column table:style-name="co1" table:number-columns-repeated="2" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co2" table:number-columns-repeated="3" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="8" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="${_maxCols - 13}"/>');
  // row 1: merged title A1:F1 and a whole-column COUNTIF in L1
  b.write(_row([
    '<table:table-cell table:style-name="ce12" table:number-columns-spanned="6" table:number-rows-spanned="1" '
        'office:value-type="string" calcext:value-type="string">${_p('Relatório de pedidos — exemplo fictício')}</table:table-cell>',
    '<table:covered-table-cell table:number-columns-repeated="5" table:style-name="ce12"/>',
    _empty(5),
    _float(0, '0', formula: 'of:=COUNTIF([.L:.L];[\$Produtos.A5])'),
    _empty(),
  ]));
  b.write(_row([_empty(13)], repeat: 3)); // rows 2-4
  // row 5: generated on (long-form date and time with seconds)
  final generated = DateTime.utc(2026, 3, 9);
  b.write(_row([
    _str('Gerado em'),
    _date(generated, style: 'ce8', text: _longDate(generated)),
    _time(14, 5, s: 30, style: 'ce10'),
    _empty(10),
  ]));
  // row 6: header
  const header = ['Data', 'Hora', 'Cliente', 'Cidade', 'Produto', 'Qtd', 'Preço', 'Total', 'Desconto', 'Situação', 'Pago', 'Observação', 'Ano'];
  b.write(_row([for (final c in header) _str(c, style: 'ce12')]));

  var r = 7; // (1-based) row number of the next data row
  const n = 4600;
  for (var i = 0; i < n; i++) {
    if (i == 20) b.write('<table:table-row-group>');
    if (i == 31) b.write('</table:table-row-group>');
    if (i > 0 && i % 997 == 0) {
      // empty stretch in the middle of the data
      b.write(_row([_empty(13)], repeat: 2));
      r += 2;
    }
    final d = _base.add(Duration(days: i ~/ 12));
    final (code, name, price) = _pick(_products);
    final qty = 1 + _int(_chance(10) ? 200 : 12);
    final discount = _pick(_discounts);
    final cells = <String>[
      // dates with a text style (@) on some of the rows
      i % 7 == 3 ? _date(d, style: 'ce6') : _date(d),
      _time(7 + _int(12), _int(60)),
      _str('${_pick(_firstNames)} ${_pick(_lastNames)}'),
      _str(_pick(_cities)),
      _str('$code $name'),
      _float(qty, '$qty'),
      _currency(price),
      _currency(double.parse((qty * price).toStringAsFixed(2)), formula: 'of:=[.F$r]*[.G$r]'),
      _percent(discount),
      _str(_pick(_statuses), extra: ' table:content-validation-name="val1"'),
      _bool(_chance(70)),
    ];
    // note column with the whitespace and markup cases
    switch (i % 23) {
      case 1:
        cells.add(_str('Entregar  na  portaria'));
      case 4:
        cells.add('<table:table-cell office:value-type="string" calcext:value-type="string">'
            '<text:p>Primeira linha<text:line-break/>segunda linha</text:p></table:table-cell>');
      case 6:
        cells.add(_str('Parágrafo 1\nParágrafo 2'));
      case 9:
        cells.add('<table:table-cell office:value-type="string" calcext:value-type="string">'
            '<text:p> (11) 5555-0100 </text:p></table:table-cell>');
      case 12:
        cells.add('<table:table-cell office:value-type="string" calcext:value-type="string">'
            '<text:p>Item<text:tab/>conferido &amp; <text:span text:style-name="T1">aprovado</text:span></text:p></table:table-cell>');
      case 15:
        cells.add('<table:table-cell office:value-type="string" calcext:value-type="string">'
            '<text:p>   espaços   no início e no fim   </text:p></table:table-cell>');
      case 18:
        cells.add(_str('Cliente pediu "nota fiscal" <urgente>'));
      default:
        cells.add(_empty());
    }
    cells.add(i % 50 == 7
        ? _error('of:=TEXT(#REF!;"AAAA")', '#REF!')
        : _float(d.year, '${d.year}', formula: 'of:=YEAR([.A$r])'));
    b.write(_row(cells));
    r++;
  }
  // repeated rows with content
  b.write(_row([_str('Linha repetida'), '<table:table-cell table:number-columns-repeated="3" office:value-type="float" office:value="0" calcext:value-type="float">${_p('0')}</table:table-cell>', _empty(9)], repeat: 3));
  r += 3;
  b.write(_tail(r - 1, 13));
  b.write('</table:table>');
  return b.toString();
}

String _productsSheet() {
  final b = StringBuffer();
  b.write('<table:table table:name="Produtos" table:style-name="ta1">');
  b.write('<table:table-column table:style-name="co1" table:number-columns-repeated="11" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="${_maxCols - 11}"/>');
  const header = ['Código', 'Nome', 'Preço', 'Estoque', 'Ativo', 'Validade', 'Margem', 'Ficha', 'Voltar', '', 'Situações'];
  b.write(_row([for (final c in header) c.isEmpty ? _empty() : _str(c, style: 'ce12')]));
  for (var i = 0; i < _products.length; i++) {
    final (code, name, price) = _products[i];
    final stock = [120, -3, 0, 45, 7, -12, 300, 0, 18, 5][i];
    final expiry = DateTime.utc(2027, 1 + i, 1 + i * 2);
    final cells = <String>[
      // code only in office:string-value, without text:p
      '<table:table-cell office:value-type="string" office:string-value="$code" calcext:value-type="string"/>',
      i == 0
          ? '<table:table-cell office:value-type="string" calcext:value-type="string">${_textP(name)}'
              '<office:annotation><dc:creator>Equipe de testes</dc:creator><dc:date>2026-03-09T10:00:00</dc:date>'
              '<text:p>Produto mais vendido</text:p></office:annotation></table:table-cell>'
          : i == 1
              ? '<table:table-cell office:value-type="string" calcext:value-type="string">${_textP(name)}'
                  '<office:annotation office:display="true"><dc:creator>Equipe de testes</dc:creator>'
                  '<text:p>Comentário visível</text:p><text:p>em duas linhas</text:p></office:annotation></table:table-cell>'
              : _str(name),
      _currency(price),
      _float(stock, stock > 0 ? '$stock' : (stock < 0 ? '(${-stock})' : '-'), style: 'ce11'),
      _bool(stock > 0),
      _date(expiry, style: 'ce8', text: _longDate(expiry)),
      _percent(0.15 + i / 100),
      '<table:table-cell office:value-type="string" calcext:value-type="string"><text:p>'
          '<text:a xlink:href="https://example.com/produtos/$code" xlink:type="simple" office:title="Ficha de $code">ver ficha</text:a></text:p></table:table-cell>',
      i == 0
          ? '<table:table-cell office:value-type="string" calcext:value-type="string"><text:p>'
              '<text:a xlink:href="#Pedidos.A1" xlink:type="simple">ir para pedidos</text:a></text:p></table:table-cell>'
          : _empty(),
      _empty(),
      i < 4 ? _str(_statuses[i]) : _empty(),
    ];
    b.write(_row(cells));
  }
  // formulas and errors
  b.write(_row([
    _str('Totais', style: 'ce12'),
    '<table:table-cell table:formula="of:=CONCATENATE([.B2];&quot; ; &quot;;[.B3])" office:value-type="string" office:string-value="Caderno A4 200 folhas ; Caneta azul (caixa c/ 50)" calcext:value-type="string">'
        '${_p('Caderno A4 200 folhas ; Caneta azul (caixa c/ 50)')}</table:table-cell>',
    '<table:table-cell table:style-name="ce3" table:formula="of:=SUM([.C2:.C11]*[.D2:.D11])" table:number-matrix-columns-spanned="1" table:number-matrix-rows-spanned="1" '
        'office:value-type="currency" office:currency="BRL" office:value="7262.59" calcext:value-type="currency">${_p(_brl(7262.59))}</table:table-cell>',
    _float(475, '475', formula: 'of:=SUM([.D2:.D11])', style: 'ce11'),
    _error('of:=1/0', '#DIV/0!'),
    _error('of:=NA()', '#N/A'),
    _float(10, '10', formula: 'of:=COUNTA([\$Pedidos.A7:.A20])'),
    _empty(4),
  ]));
  b.write(_tail(12, 11));
  b.write('</table:table>');
  return b.toString();
}

String _contactsSheet() {
  final b = StringBuffer();
  b.write('<table:table table:name="Contatos" table:style-name="ta1">');
  b.write('<table:table-column table:style-name="co1" table:number-columns-repeated="11" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="${_maxCols - 11}"/>');
  // A1:C1 merged and empty: LibreOffice writes a self-closing anchor
  b.write(_row([
    '<table:table-cell table:style-name="ce12" table:number-columns-spanned="3" table:number-rows-spanned="1"/>',
    '<table:covered-table-cell table:number-columns-repeated="2" table:style-name="ce12"/>',
    _empty(8),
  ]));
  b.write(_row([_empty(11)], repeat: 2));
  b.write(_row([_empty(8), _str('Setor', style: 'ce12'), _str('Telefone', style: 'ce12'), _str('E-mail', style: 'ce12')]));
  const departments = [
    ('Atendimento ao cliente', '0800 000 0000', 'atendimento@example.com'),
    ('Financeiro', ' (11) 5555-0101 ', 'financeiro@example.com'),
    ('Logística', '(11) 5555-0102  /  5555-0103', 'logistica@example.com'),
    ('Suporte técnico', '(11) 5555-0104', 'suporte@example.org'),
    ('Diretoria', '(11) 5555-0105', 'diretoria@example.net'),
  ];
  var r = 5;
  for (final (dept, phone, mail) in departments) {
    b.write(_row([
      _empty(8),
      _str(dept),
      '<table:table-cell office:value-type="string" calcext:value-type="string">${_p(_esc(phone).replaceAll('  ', ' <text:s/>'))}</table:table-cell>',
      _str(mail),
    ]));
    r++;
    // merged I:J title for each department
    b.write(_row([
      _empty(8),
      '<table:table-cell table:style-name="ce12" table:number-columns-spanned="2" table:number-rows-spanned="1" office:value-type="string" calcext:value-type="string">${_p('Ramais — ${_esc(dept)}')}</table:table-cell>',
      '<table:covered-table-cell/>',
      _empty(),
    ]));
    r++;
  }
  // merged block of 2 columns × 3 rows
  b.write(_row([
    '<table:table-cell table:number-columns-spanned="2" table:number-rows-spanned="3" office:value-type="string" calcext:value-type="string">'
        '<text:p>Observações</text:p><text:p>gerais</text:p></table:table-cell>',
    '<table:covered-table-cell/>',
    _empty(9),
  ]));
  b.write(_row(['<table:covered-table-cell table:number-columns-repeated="2"/>', _empty(9)], repeat: 2));
  r += 3;
  b.write(_tail(r - 1, 11));
  b.write('</table:table>');
  return b.toString();
}

String _controlSheet() {
  final b = StringBuffer();
  b.write('<table:table table:name="Controle" table:style-name="ta1">');
  b.write('<table:table-column table:style-name="co1" table:number-columns-repeated="9" table:default-cell-style-name="Default"/>'
      '<table:table-column table:style-name="co1" table:number-columns-repeated="${_maxCols - 9}"/>');
  const header = ['Nº', 'Data', 'Início', 'Fim', 'Saldo', 'Conferido', 'Código', 'Data (dd/mm/aaaa)', 'Responsável'];
  b.write(_row([for (final c in header) _str(c, style: 'ce12')]));
  b.write(_row([_empty(9)], repeat: 4)); // rows 2-5 empty
  const n = 3350;
  for (var i = 0; i < n; i++) {
    final d = _base.add(Duration(days: i ~/ 3));
    final h = 6 + _int(14), m = _int(60);
    final dur = 5 + _int(90);
    final endH = h + (m + dur) ~/ 60, endM = (m + dur) % 60;
    final balance = _int(41) - 20;
    b.write(_row([
      _float(i + 1, '${i + 1}'),
      _date(d),
      _time(h, m),
      _time(endH, endM),
      _float(balance, balance > 0 ? '$balance' : (balance < 0 ? '(${-balance})' : '-'), style: 'ce11'),
      _bool(_chance(80)),
      // number with a text style (@)
      _float(1000 + i, '${1000 + i}', style: 'ce6'),
      _date(d, style: 'ce7', text: _ddmmyyyy(d)),
      i % 10 == 0 ? _empty() : _str('${_pick(_firstNames)} ${_pick(_lastNames)}'),
    ]));
  }
  b.write(_tail(5 + n, 9));
  b.write('</table:table>');
  return b.toString();
}

String _hiddenSheet() => '<table:table table:name="Oculta" table:style-name="ta2">'
    '<table:table-column table:style-name="co1" table:number-columns-repeated="$_maxCols"/>'
    '${_row([_str('Planilha oculta (fictícia)'), _float(42, '42'), _empty(_maxCols - 2)])}'
    '${_row([_empty(_maxCols)], repeat: _maxRows - 2)}'
    '</table:table>';

// ---------------------------------------------------------------- parts

const _ns = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
    'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" '
    'xmlns:xlink="http://www.w3.org/1999/xlink" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" '
    'xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" '
    'xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0" '
    'xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" '
    'xmlns:of="urn:oasis:names:tc:opendocument:xmlns:of:1.2" '
    'xmlns:calcext="urn:org:documentfoundation:names:experimental:calc:xmlns:calcext:1.0" '
    'xmlns:loext="urn:org:documentfoundation:names:experimental:office:xmlns:loext:1.0" '
    'xmlns:config="urn:oasis:names:tc:opendocument:xmlns:config:1.0"';

const _numberStyles = '<number:date-style style:name="N37" number:automatic-order="true">'
    '<number:month number:style="long"/><number:text>/</number:text><number:day number:style="long"/>'
    '<number:text>/</number:text><number:year/></number:date-style>'
    '<number:date-style style:name="N36" number:automatic-order="true">'
    '<number:day number:style="long"/><number:text>/</number:text><number:month number:style="long"/>'
    '<number:text>/</number:text><number:year number:style="long"/></number:date-style>'
    '<number:date-style style:name="N105" number:language="pt" number:country="BR">'
    '<number:day/><number:text> de </number:text><number:month number:style="long" number:textual="true"/>'
    '<number:text> de </number:text><number:year number:style="long"/></number:date-style>'
    '<number:time-style style:name="N60"><number:hours number:style="long"/><number:text>:</number:text>'
    '<number:minutes number:style="long"/></number:time-style>'
    '<number:time-style style:name="N61"><number:hours number:style="long"/><number:text>:</number:text>'
    '<number:minutes number:style="long"/><number:text>:</number:text><number:seconds number:style="long"/></number:time-style>'
    '<number:currency-style style:name="N101P0" style:volatile="true" number:language="pt" number:country="BR">'
    '<number:currency-symbol number:language="pt" number:country="BR">R\$</number:currency-symbol><number:text> </number:text>'
    '<number:number number:decimal-places="2" number:min-decimal-places="2" number:min-integer-digits="1" number:grouping="true"/></number:currency-style>'
    '<number:currency-style style:name="N101" number:language="pt" number:country="BR"><style:text-properties fo:color="#ff0000"/>'
    '<number:text>-</number:text><number:currency-symbol number:language="pt" number:country="BR">R\$</number:currency-symbol><number:text> </number:text>'
    '<number:number number:decimal-places="2" number:min-decimal-places="2" number:min-integer-digits="1" number:grouping="true"/>'
    '<style:map style:condition="value()&gt;=0" style:apply-style-name="N101P0"/></number:currency-style>'
    '<number:percentage-style style:name="N102"><number:number number:decimal-places="2" number:min-decimal-places="2" number:min-integer-digits="1"/>'
    '<number:text>%</number:text></number:percentage-style>'
    '<number:boolean-style style:name="N103"><number:boolean/></number:boolean-style>'
    '<number:text-style style:name="N104"><number:text-content/></number:text-style>'
    '<number:number-style style:name="N106P0" style:volatile="true"><number:number number:decimal-places="0" number:min-decimal-places="0" number:min-integer-digits="1"/></number:number-style>'
    '<number:number-style style:name="N106P1" style:volatile="true"><number:text>(</number:text>'
    '<number:number number:decimal-places="0" number:min-decimal-places="0" number:min-integer-digits="1"/><number:text>)</number:text></number:number-style>'
    '<number:number-style style:name="N106"><number:text>-</number:text>'
    '<style:map style:condition="value()&gt;0" style:apply-style-name="N106P0"/>'
    '<style:map style:condition="value()&lt;0" style:apply-style-name="N106P1"/></number:number-style>';

String _cellStyle(String name, String? ds, {bool bold = false}) =>
    '<style:style style:name="$name" style:family="table-cell" style:parent-style-name="Default"'
    '${ds != null ? ' style:data-style-name="$ds"' : ''}>'
    '${bold ? '<style:text-properties fo:font-weight="bold"/>' : ''}</style:style>';

String _content() {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n');
  b.write('<office:document-content $_ns office:version="1.3">');
  b.write('<office:scripts/><office:font-face-decls/>');
  b.write('<office:automatic-styles>');
  b.write('<style:style style:name="co1" style:family="table-column"><style:table-column-properties fo:break-before="auto" style:column-width="2.258cm"/></style:style>');
  b.write('<style:style style:name="co2" style:family="table-column"><style:table-column-properties fo:break-before="auto" style:column-width="5.5cm"/></style:style>');
  b.write('<style:style style:name="ro1" style:family="table-row"><style:table-row-properties style:row-height="0.452cm" fo:break-before="auto" style:use-optimal-row-height="true"/></style:style>');
  b.write('<style:style style:name="ta1" style:family="table" style:master-page-name="Default"><style:table-properties table:display="true" style:writing-mode="lr-tb"/></style:style>');
  b.write('<style:style style:name="ta2" style:family="table" style:master-page-name="Default"><style:table-properties table:display="false" style:writing-mode="lr-tb"/></style:style>');
  b.write(_numberStyles);
  b.write(_cellStyle('ce1', 'N37'));
  b.write(_cellStyle('ce2', 'N60'));
  b.write(_cellStyle('ce3', 'N101'));
  b.write(_cellStyle('ce4', 'N102'));
  b.write(_cellStyle('ce5', 'N103'));
  b.write(_cellStyle('ce6', 'N104'));
  b.write(_cellStyle('ce7', 'N36'));
  b.write(_cellStyle('ce8', 'N105'));
  b.write(_cellStyle('ce10', 'N61'));
  b.write(_cellStyle('ce11', 'N106'));
  b.write(_cellStyle('ce12', null, bold: true));
  b.write('<style:style style:name="gr1" style:family="graphic"><style:graphic-properties draw:stroke="none" draw:fill="none"/></style:style>');
  b.write('<style:style style:name="P1" style:family="paragraph"><style:paragraph-properties fo:text-align="center"/></style:style>');
  b.write('<style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style>');
  b.write('</office:automatic-styles>');
  b.write('<office:body><office:spreadsheet>');
  b.write('<table:calculation-settings table:automatic-find-labels="false" table:use-regular-expressions="false" table:use-wildcards="true"/>');
  b.write('<table:content-validations><table:content-validation table:name="val1" '
      'table:condition="of:cell-content-is-in-list(${_statuses.map((s) => '&quot;${_esc(s)}&quot;').join(';')})" '
      'table:allow-empty-cell="true" table:base-cell-address="Pedidos.J7" table:display-list="unsorted">'
      '<table:error-message table:message-type="stop" table:display="true"/></table:content-validation></table:content-validations>');
  b.write(_ordersSheet());
  b.write(_productsSheet());
  b.write(_contactsSheet());
  b.write(_controlSheet());
  b.write(_hiddenSheet());
  b.write('<table:named-expressions>'
      '<table:named-range table:name="Excel_BuiltIn__FilterDatabase" table:base-cell-address="\$Pedidos.\$A\$1" table:cell-range-address="\$Pedidos.\$A\$6:.\$M\$4613"/>'
      '<table:named-range table:name="ListaSituacoes" table:base-cell-address="\$Produtos.\$A\$1" table:cell-range-address="\$Produtos.\$K\$2:.\$K\$5"/>'
      '<table:named-expression table:name="Taxa" table:base-cell-address="\$Produtos.\$A\$1" table:expression="of:=0,05"/>'
      '</table:named-expressions>');
  b.write('<table:database-ranges><table:database-range table:name="__Anonymous_Sheet_DB__0" '
      'table:target-range-address="Pedidos.A6:Pedidos.M4613" table:display-filter-buttons="true"/></table:database-ranges>');
  b.write('</office:spreadsheet></office:body></office:document-content>');
  return b.toString();
}

String _styles() => '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<office:document-styles $_ns office:version="1.3">'
    '<office:font-face-decls/>'
    '<office:styles>'
    '<style:default-style style:family="table-cell"><style:paragraph-properties style:tab-stop-distance="1.25cm"/>'
    '<style:text-properties style:font-name="Liberation Sans" fo:language="pt" fo:country="BR"/></style:default-style>'
    '<number:number-style style:name="N0"><number:number number:min-integer-digits="1"/></number:number-style>'
    '<style:style style:name="Default" style:family="table-cell"/>'
    '</office:styles>'
    '<office:automatic-styles><style:page-layout style:name="pm1"><style:page-layout-properties style:writing-mode="lr-tb"/></style:page-layout></office:automatic-styles>'
    '<office:master-styles><style:master-page style:name="Default" style:page-layout-name="pm1">'
    '<style:header><text:p><text:sheet-name>???</text:sheet-name></text:p></style:header>'
    '<style:footer><text:p>Página <text:page-number>1</text:page-number></text:p></style:footer>'
    '</style:master-page></office:master-styles>'
    '</office:document-styles>';

String _meta() => '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<office:document-meta $_ns office:version="1.3"><office:meta>'
    '<meta:generator>sheetjs_dart/tool/gen_amostra.dart</meta:generator>'
    '<dc:title>Amostra fictícia</dc:title>'
    '<dc:subject>Fixture de testes</dc:subject>'
    '<meta:initial-creator>Equipe de testes</meta:initial-creator>'
    '<dc:creator>Equipe de testes</dc:creator>'
    '<meta:creation-date>2026-03-09T10:00:00</meta:creation-date>'
    '<dc:date>2026-03-09T11:30:00</dc:date>'
    '<meta:keyword>teste</meta:keyword><meta:keyword>ods</meta:keyword>'
    '<meta:document-statistic meta:table-count="5"/>'
    '</office:meta></office:document-meta>';

String _settings() => '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<office:document-settings $_ns office:version="1.3"><office:settings>'
    '<config:config-item-set config:name="ooo:view-settings">'
    '<config:config-item config:name="VisibleAreaTop" config:type="int">0</config:config-item>'
    '<config:config-item-map-indexed config:name="Views"><config:config-item-map-entry>'
    '<config:config-item config:name="ViewId" config:type="string">view1</config:config-item>'
    '<config:config-item config:name="ActiveTable" config:type="string">Pedidos</config:config-item>'
    '</config:config-item-map-entry></config:config-item-map-indexed></config:config-item-set>'
    '<config:config-item-set config:name="ooo:configuration-settings">'
    '<config:config-item config:name="PrinterName" config:type="string"/>'
    '</config:config-item-set></office:settings></office:document-settings>';

const _manifest = '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">'
    '<manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/>'
    '<manifest:file-entry manifest:full-path="Configurations2/" manifest:media-type="application/vnd.sun.xml.ui.configuration"/>'
    '<manifest:file-entry manifest:full-path="Pictures/logotipo.png" manifest:media-type="image/png"/>'
    '<manifest:file-entry manifest:full-path="Thumbnails/thumbnail.png" manifest:media-type="image/png"/>'
    '<manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="settings.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>'
    '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
    '</manifest:manifest>';

// ---------------------------------------------------------------- PNG

Uint8List _png(int w, int h, int Function(int x, int y) rgb) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    for (var x = 0; x < w; x++) {
      final c = rgb(x, y);
      raw
        ..addByte((c >> 16) & 255)
        ..addByte((c >> 8) & 255)
        ..addByte(c & 255);
    }
  }
  final data = raw.takeBytes();
  var a = 1, b2 = 0;
  for (final v in data) {
    a = (a + v) % 65521;
    b2 = (b2 + a) % 65521;
  }
  final z = BytesBuilder()
    ..add([0x78, 0x9c])
    ..add(deflateRaw(data, level: 9))
    ..add(_be32((b2 << 16) | a));
  Uint8List chunk(String type, List<int> d) {
    final t = ascii.encode(type);
    return Uint8List.fromList([..._be32(d.length), ...t, ...d, ..._be32(crc32([...t, ...d]))]);
  }

  return Uint8List.fromList([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
    ...chunk('IHDR', [..._be32(w), ..._be32(h), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', z.takeBytes()),
    ...chunk('IEND', const []),
  ]);
}

List<int> _be32(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];

// ---------------------------------------------------------------- CSV

String _csv() {
  final b = StringBuffer('nome,idade,saldo,cadastro,ativo,cidade,observação »\n');
  for (var i = 0; i < 96; i++) {
    final name = '${_pick(_firstNames)} ${_pick(_lastNames)}';
    final age = 18 + _int(60);
    final balance = (_int(200000) - 50000) / 100;
    final d = _base.add(Duration(days: _int(900)));
    final note = switch (i % 8) {
      1 => '"vírgula, no meio"',
      3 => '"aspas ""duplas"""',
      5 => '"quebra\nde linha"',
      6 => '',
      _ => 'ok',
    };
    b.write('$name,$age,${_num(balance)},${_two(d.month)}/${_two(d.day)}/${d.year},'
        '${_chance(50) ? 'TRUE' : 'FALSE'},${_pick(_cities)},$note\n');
  }
  return b.toString();
}

// ---------------------------------------------------------------- main

void main() {
  final when = DateTime.utc(2026, 3, 9, 11, 30);
  final w = ZipWriter()
    ..addFile('mimetype', ascii.encode('application/vnd.oasis.opendocument.spreadsheet'), compress: false, lastModified: when)
    ..addFile('Configurations2/', Uint8List(0), compress: false, lastModified: when)
    ..addFile('Pictures/logotipo.png', _png(320, 320, (x, y) => ((x * 255 ~/ 320) << 16) | ((y * 255 ~/ 320) << 8) | (((x ^ y) & 0x3f) * 4)), lastModified: when)
    ..addFile('Thumbnails/thumbnail.png', _png(64, 64, (x, y) => (x + y).isEven ? 0xdddddd : 0xffffff), lastModified: when)
    ..addFile('styles.xml', utf8.encode(_styles()), lastModified: when)
    ..addFile('settings.xml', utf8.encode(_settings()), lastModified: when)
    ..addFile('meta.xml', utf8.encode(_meta()), lastModified: when)
    ..addFile('content.xml', utf8.encode(_content()), lastModified: when)
    ..addFile('META-INF/manifest.xml', utf8.encode(_manifest), lastModified: when);
  final bytes = w.finish();
  File('test/fixtures/amostra.ods').writeAsBytesSync(bytes);
  File('test/fixtures/dados.csv').writeAsStringSync(_csv());
  stdout.writeln('test/fixtures/amostra.ods: ${bytes.length} bytes; test/fixtures/dados.csv');
}
