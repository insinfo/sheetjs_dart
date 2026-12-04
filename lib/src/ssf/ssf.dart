/// SSF ("SpreadSheet Format"): motor de formatação de números no estilo do
/// Excel, portado fielmente do SheetJS 0.20.3 (`bits/10_ssf.js` e
/// `bits/11_ssfutils.js`, licença Apache-2.0).
///
/// Dart puro, sem dependências (roda na VM, AOT e web). A meta é produzir
/// exatamente as mesmas strings que `XLSX.SSF.format` — inclusive nas
/// esquisitices e exceções do original. Ver `test/ssf_test.dart`, que compara
/// milhares de casos gerados no próprio SheetJS.
///
/// Desempenho: o formato é analisado uma única vez (cache por string) e a
/// escolha dos ramos de `write_num` (que no JS são ~20 RegExp por chamada) fica
/// guardada num plano; os caminhos quentes (`General`, `#,##0.00`, datas) não
/// usam expressões regulares.
library;

import 'dates.dart';
import 'js_num.dart';

part 'ssf_eval.dart';
part 'ssf_number.dart';
part 'ssf_tables.dart';

/// Código de data, como o objeto devolvido por `SSF_parse_date_code`.
///
/// Os nomes dos campos são os mesmos do SheetJS (maiúsculas inclusive), para
/// facilitar o port de outros módulos:
///
/// | campo | significado                                                  |
/// |-------|--------------------------------------------------------------|
/// | `D`   | dias: parte inteira do número de série (sem o ajuste 1904)   |
/// | `T`   | segundos inteiros do dia (`floor(86400 * fração)`)           |
/// | `u`   | fração de segundo restante (double; 0 se < 1e-6)             |
/// | `y`   | ano                                                          |
/// | `m`   | mês (1–12)                                                   |
/// | `d`   | dia do mês (0 para o "00/01/1900" do número 0)               |
/// | `H`   | hora (0–23)                                                  |
/// | `M`   | minuto                                                       |
/// | `S`   | segundo                                                      |
/// | `q`   | dia da semana (0 = domingo)                                  |
///
/// Há também apelidos descritivos (`days`, `seconds`, `year`...).
class SSFDateCode {
  final int D, T;
  final double u;
  final int y, m, d, H, M, S, q;

  const SSFDateCode({
    required this.D,
    required this.T,
    required this.u,
    required this.y,
    required this.m,
    required this.d,
    required this.H,
    required this.M,
    required this.S,
    required this.q,
  });

  int get days => D;
  int get seconds => T;
  double get fraction => u;
  int get year => y;
  int get month => m;
  int get day => d;
  int get hour => H;
  int get minute => M;
  int get second => S;
  int get weekday => q;

  Map<String, num> toMap() =>
      {'D': D, 'T': T, 'u': u, 'y': y, 'm': m, 'd': d, 'H': H, 'M': M, 'S': S, 'q': q};

  @override
  bool operator ==(Object other) =>
      other is SSFDateCode &&
      other.D == D &&
      other.T == T &&
      other.u == u &&
      other.y == y &&
      other.m == m &&
      other.d == d &&
      other.H == H &&
      other.M == M &&
      other.S == S &&
      other.q == q;

  @override
  int get hashCode => Object.hash(D, T, u, y, m, d, H, M, S, q);

  @override
  String toString() => 'SSFDateCode${toMap()}';
}

/// API do SSF (equivalente a `XLSX.SSF`).
abstract final class SSF {
  static Map<int, String> _table = Map.of(_initTable);

  /// Formata [value] com [fmt] (String do formato ou int índice da tabela).
  ///
  /// [value] pode ser `num`, `bool`, `String`, `DateTime` ou `null`.
  /// `DateTime` é convertido para número de série com [datenum] (hora de
  /// parede UTC). Outros tipos lançam [ArgumentError].
  ///
  /// [table] substitui a tabela global na busca de índices (como `opts.table`)
  /// e [dateNF] substitui o formato 14 / `m/d/yy` (como `opts.dateNF`).
  ///
  /// Lança exceção nos mesmos casos em que o SheetJS lança (formato inválido,
  /// mais de 4 seções, `"dd.mm.yyyy"` etc.).
  static String format(Object fmt, Object? value,
      {bool date1904 = false, Map<int, String>? table, String? dateNF}) {
    final sfmt = _resolveFmt(fmt, table, dateNF);
    if (_isGeneral(sfmt, 0)) return _generalOf(value, date1904, table, dateNF);
    _checkValue(value);
    if (value is DateTime) value = datenum(value, date1904: date1904);
    final cf = _compile(sfmt);
    final err = cf.error;
    if (err != null) throw err;
    _Section sec;
    int flen;
    if (value is num) {
      sec = cf.choose(value.toDouble());
      flen = cf.l;
    } else {
      sec = cf.text;
      flen = 4;
    }
    if (sec.isGeneral) return _generalOf(value, date1904, table, dateNF);
    double vnum;
    String? vstr;
    if (value is bool) {
      vstr = value ? 'TRUE' : 'FALSE';
      vnum = double.nan;
    } else if (value == null || value == '') {
      return '';
    } else if (value is String) {
      vstr = value;
      vnum = jsStringToNumber(value);
      if (vnum.isNaN && sec.hasZero) return '#NUM!';
      if (!vnum.isFinite && sec.hasZero) return '#DIV/0!';
    } else {
      vnum = (value as num).toDouble();
      if (vnum.isNaN && sec.hasZero) return '#NUM!';
      if (!vnum.isFinite && sec.hasZero) return '#DIV/0!';
    }
    return _render(sec, flen, vnum, vstr, date1904);
  }

  /// Como `SSF_load`: grava [fmt] na tabela e devolve o índice usado. Sem
  /// [idx], reaproveita o índice de um formato idêntico ou o primeiro livre
  /// entre 0 e 0x187 (0x187 se não houver).
  static int load(String fmt, [int? idx]) {
    if (idx == null) {
      var id = -1;
      for (var i = 0; i < 0x0188; ++i) {
        final cur = _table[i];
        if (cur == null) {
          if (id < 0) id = i;
          continue;
        }
        if (cur == fmt) {
          id = i;
          break;
        }
      }
      if (id < 0) id = 0x187;
      idx = id;
    }
    _table[idx] = fmt;
    return idx;
  }

  /// Como `SSF__load` (bits/11_ssfutils.js): igual a [load], mas antes
  /// corrige formatos inválidos conhecidos gravados por outras ferramentas
  /// (ex.: `d.m` do Google Sheets vira `d\.m`).
  static int loadFixed(String fmt, [int? idx]) => load(_badFormats[fmt] ?? fmt, idx);

  /// Como `SSF_load_table`: carrega todos os índices 0..0x187 de [tbl].
  static void loadTable(Map<int, String> tbl) {
    for (var i = 0; i != 0x0188; ++i) {
      final f = tbl[i];
      if (f != null) load(f, i);
    }
  }

  /// Cópia da tabela atual de formatos.
  static Map<int, String> getTable() => Map.of(_table);

  /// Volta à tabela padrão (`SSF_init_table`: 0..22, 37..40, 45..49 e 56).
  static void resetTable() {
    _table = Map.of(_initTable);
  }

  /// Formatos implícitos do Excel (`SSFImplicit` do SheetJS), usados pelos
  /// leitores quando o arquivo referencia um índice sem defini-lo.
  static Map<int, String> get implicitFormats => _implicit;

  /// Como `fmt_is_date`: o formato contém partes de data/hora?
  static bool isDate(String fmt) => _fmtIsDate(fmt);

  /// Como `SSF_parse_date_code`. Devolve `null` fora de [0, 2958465] e também
  /// para NaN (o JS devolveria um objeto com campos NaN, que não cabem em
  /// `int`). [b2] ativa o (aproximado) calendário hijri do formato `B2`.
  static SSFDateCode? parseDateCode(num v, {bool date1904 = false, bool b2 = false}) {
    final dc = _parseDateCode(v.toDouble(), date1904, b2);
    if (dc == null || dc.T.isNaN) return null;
    return SSFDateCode(
        D: dc.D,
        T: dc.T.toInt(),
        u: dc.u,
        y: dc.y,
        m: dc.m,
        d: dc.d,
        H: dc.H.toInt(),
        M: dc.M.toInt(),
        S: dc.S.toInt(),
        q: dc.q);
  }

  /// Como `SSF_general`: o formato "General" do Excel.
  static String general(Object? value,
          {bool date1904 = false, Map<int, String>? table, String? dateNF}) =>
      _generalOf(value, date1904, table, dateNF);

  /// Limpa os caches internos de formatos compilados (útil em testes ou
  /// para liberar memória depois de processar muitos formatos distintos).
  static void clearCache() {
    _fmtCache.clear();
    _lastFmt = null;
    _lastCompiled = null;
    _secCache1.clear();
    _secCacheN.clear();
    _numFmtCache.clear();
  }
}

// ---------------------------------------------------------------------------
// General
// ---------------------------------------------------------------------------

void _checkValue(Object? value) {
  if (value == null || value is num || value is String || value is bool || value is DateTime) {
    return;
  }
  throw ArgumentError.value(value, 'value', 'tipo não suportado pelo SSF');
}

String _generalOf(Object? v, bool date1904, Map<int, String>? table, String? dateNF) {
  if (v is String) return v;
  if (v is int) {
    if (v >= -2147483648 && v <= 2147483647) return v.toString();
    return _generalNum(v.toDouble());
  }
  if (v is double) return _generalNum(v);
  if (v is bool) return v ? 'TRUE' : 'FALSE';
  if (v == null) return '';
  if (v is DateTime) {
    return SSF.format(14, datenum(v, date1904: date1904),
        date1904: date1904, table: table, dateNF: dateNF);
  }
  throw ArgumentError.value(v, 'value', 'unsupported value in General format');
}

/// `SSF_general` para números.
String _generalNum(double v) {
  if (isInt32(v)) return v == 0 ? '0' : v.toInt().toString();
  if (!v.isFinite) return v.isNaN ? '#NUM!' : '#DIV/0!';
  final V = jsFloorLog10(v.abs());
  // Atalho exato (sem conversões nativas) para os casos comuns:
  // * -4 <= V <= -1: o SheetJS faz strip(toPrecision(10 + V));
  // * 0 <= V <= 9: faz toFixed(12) e, se não couber, toPrecision(10). Quando
  //   toFixed(12) cabe em 11/12 caracteres, ele tem no máximo 10-k casas
  //   (k = dígitos inteiros) e coincide com o arredondamento a 10 algarismos;
  //   então o resultado é sempre strip(toPrecision(10)) — salvo quando este
  //   vira exponencial (vai-um para 1e10), caso deixado ao caminho literal.
  if (V >= -4 && V <= 9) {
    final s = toPrecisionStrippedFast(v, V < 0 ? 10 + V : 10, V);
    if (s != null) return s;
  }
  return _generalNumSlow(v, V);
}

/// Port literal de `SSF_general_num` (dado V já calculado).
String _generalNumSlow(double v, int V) {
  String o;
  if (V >= -4 && V <= -1) {
    o = jsToPrecision(v, 10 + V);
  } else if (V.abs() <= 9) {
    o = _smallExp(v);
  } else if (V == 10) {
    o = jsSubstr(jsToFixed(v, 10), 0, 12);
  } else {
    o = _largeExp(v);
  }
  return _stripDecimal(_normalizeExp(o.toUpperCase()));
}

/// `SSF_strip_decimal`: `/(?:\.0*|(\.\d*[1-9])0+)$/` → `$1`.
String _stripDecimal(String o) {
  final p = o.lastIndexOf('.');
  if (p < 0) return o;
  for (var i = p + 1; i < o.length; ++i) {
    final c = o.codeUnitAt(i);
    if (c < 48 || c > 57) return o;
  }
  var e = o.length;
  while (e > p + 1 && o.codeUnitAt(e - 1) == 48) {
    e--;
  }
  if (e == p + 1) return o.substring(0, p); // só zeros: remove o ponto
  return e == o.length ? o : o.substring(0, e);
}

final RegExp _reNormExp1 = RegExp(r'(?:\.0*|(\.\d*[1-9])0+)[Ee]');
final RegExp _reNormExp2 = RegExp(r'(E[+-])(\d)$');

/// `SSF_normalize_exp`.
String _normalizeExp(String o) {
  if (!o.contains('E')) return o;
  return o
      .replaceFirstMapped(_reNormExp1, (m) => '${m[1] ?? ''}E')
      .replaceFirstMapped(_reNormExp2, (m) => '${m[1]}0${m[2]}');
}

/// `SSF_small_exp`.
String _smallExp(double v) {
  final w = v < 0 ? 12 : 11;
  var o = _stripDecimal(jsToFixed(v, 12));
  if (o.length <= w) return o;
  o = jsToPrecision(v, 10);
  if (o.length <= w) return o;
  return jsToExponential(v, 5);
}

/// `SSF_large_exp`.
String _largeExp(double v) {
  final o = _stripDecimal(jsToFixed(v, 11));
  return (o.length > (v < 0 ? 12 : 11) || o == '0' || o == '-0')
      ? jsToPrecision(v, 6)
      : o;
}

// ---------------------------------------------------------------------------
// Resolução do formato e escolha da seção (SSF_format / choose_fmt)
// ---------------------------------------------------------------------------

String _resolveFmt(Object fmt, Map<int, String>? table, String? dateNF) {
  final hasNF = dateNF != null && dateNF.isNotEmpty;
  if (fmt is String) return (fmt == 'm/d/yy' && hasNF) ? dateNF : fmt;
  if (fmt is num) {
    if (fmt == 14 && hasNF) return dateNF;
    int? idx;
    if (fmt is int) {
      idx = fmt;
    } else if (fmt.isFinite && fmt == fmt.truncateToDouble()) {
      idx = fmt.toInt();
    }
    if (idx == null) return 'General';
    var s = (table ?? SSF._table)[idx];
    if (s == null) {
      final dm = _defaultMap[idx];
      if (dm != null) {
        final t = table?[dm];
        s = (t != null && t.isNotEmpty) ? t : SSF._table[dm];
      }
    }
    if (s == null) {
      final ds = _defaultStr[idx];
      s = (ds != null && ds.isNotEmpty) ? ds : 'General';
    }
    return s;
  }
  return '';
}

/// Seção de formato compilada para um dado `flen === 1`.
class _Section {
  final String str;
  final bool flen1;
  final bool isGeneral;
  final bool hasZero;
  _Tok? _ok, _nul;
  _Section(this.str, this.flen1)
      : isGeneral = _isGeneral(str, 0),
        hasZero = str.contains('0');
  _Tok get ok => _ok ??= _tokenize(str, flen1, true);
  _Tok get nul => _nul ??= _tokenize(str, flen1, false);
}

final Map<String, _Section> _secCache1 = {};
final Map<String, _Section> _secCacheN = {};

_Section _section(String s, int flen) {
  final cache = flen == 1 ? _secCache1 : _secCacheN;
  var r = cache[s];
  if (r == null) {
    if (cache.length > 20000) cache.clear();
    r = cache[s] = _Section(s, flen == 1);
  }
  return r;
}

/// Condição `[>100]` etc. (cfregex2 + chkcond).
class _Cond {
  final String op;
  final double thresh;
  _Cond(this.op, this.thresh);
  bool test(double v) {
    switch (op) {
      case '=':
        return v == thresh;
      case '>':
        return v > thresh;
      case '<':
        return v < thresh;
      case '<>':
        return v != thresh;
      case '>=':
        return v >= thresh;
      case '<=':
        return v <= thresh;
    }
    return false;
  }
}

final RegExp _cfregex2 = RegExp(r'\[(=|>[=]?|<[>=]?)(-?\d+(?:\.\d*)?)\]');
final RegExp _cfAny = RegExp(r'\[[=<>]');

_Cond? _cond(String s) {
  final m = _cfregex2.firstMatch(s);
  if (m == null) return null;
  return _Cond(m[1]!, jsStringToNumber(m[2]!));
}

/// Formato completo analisado (SSF_split_fmt + preparação do choose_fmt).
class _Compiled {
  Object? error;
  int l = 0;
  late final _Section s0, s1, s2, text;
  bool brackets = false, hasCond = false;
  _Cond? m1, m2;

  _Section choose(double v) {
    if (!v.isFinite) v = 0;
    if (brackets && hasCond) {
      final c1 = m1, c2 = m2;
      if (c1 != null && c1.test(v)) return s0;
      if (c2 != null && c2.test(v)) return s1;
      return (c1 != null && c2 != null) ? s2 : s1;
    }
    return v > 0 ? s0 : (v < 0 ? s1 : s2);
  }
}

final Map<String, _Compiled> _fmtCache = {};

// Último formato usado: planilhas formatam colunas inteiras com o mesmo
// objeto String, então a comparação por identidade evita o hash do Map.
String? _lastFmt;
_Compiled? _lastCompiled;

_Compiled _compile(String f) {
  if (identical(f, _lastFmt)) return _lastCompiled!;
  var c = _fmtCache[f];
  if (c != null) {
    _lastFmt = f;
    _lastCompiled = c;
    return c;
  }
  if (_fmtCache.length > 20000) _fmtCache.clear();
  c = _fmtCache[f] = _Compiled();
  // SSF_split_fmt
  final parts = <String>[];
  var inStr = false;
  final len = f.length;
  var j = 0;
  for (var i = 0; i < len; ++i) {
    switch (f.codeUnitAt(i)) {
      case 34:
        inStr = !inStr;
      case 95:
      case 42:
      case 92:
        ++i;
      case 59:
        parts.add(f.substring(j, i));
        j = i + 1;
    }
  }
  parts.add(j <= len ? f.substring(j) : '');
  if (inStr) {
    c.error = FormatException('Format |$f| unterminated string ');
    return c;
  }
  // choose_fmt (parte independente do valor)
  var l = parts.length;
  final lat = parts[l - 1].indexOf('@');
  if (l < 4 && lat > -1) --l;
  if (parts.length > 4) {
    c.error = FormatException('cannot find right format for |${parts.join('|')}|');
    return c;
  }
  c.l = l;
  c.text = _section(parts.length == 4 || lat > -1 ? parts[parts.length - 1] : '@', 4);
  List<String> four;
  switch (parts.length) {
    case 1:
      four = lat > -1
          ? ['General', 'General', 'General', parts[0]]
          : [parts[0], parts[0], parts[0], '@'];
    case 2:
      four = lat > -1
          ? [parts[0], parts[0], parts[0], parts[1]]
          : [parts[0], parts[1], parts[0], '@'];
    case 3:
      four = lat > -1
          ? [parts[0], parts[1], parts[0], parts[2]]
          : [parts[0], parts[1], parts[2], '@'];
    default:
      four = parts;
  }
  c.s0 = _section(four[0], l);
  c.s1 = _section(four[1], l);
  c.s2 = _section(four[2], l);
  c.brackets = four[0].contains('[') || four[1].contains('[');
  if (c.brackets && (_cfAny.hasMatch(four[0]) || _cfAny.hasMatch(four[1]))) {
    c.hasCond = true;
    c.m1 = _cond(four[0]);
    c.m2 = _cond(four[1]);
  }
  return c;
}

// ---------------------------------------------------------------------------
// Renderização (eval_fmt com a seção já compilada)
// ---------------------------------------------------------------------------

_DC? _computeDt(double v, bool isStr, bool date1904, bool b2) {
  if (isStr) {
    // SSF_parse_date_code com string: a comparação converte, mas
    // `v.toPrecision` não existe em string → TypeError no JS.
    if (v > 2958465 || v < 0) return null;
    throw _JsTypeError('v.toPrecision is not a function');
  }
  return _parseDateCode(v, date1904, b2);
}

/// Propaga "vai-um" de segundos/minutos/horas/dias (fase 2 do eval_fmt).
_DC _carryTime(_DC dt) {
  if (dt.S >= 60) {
    dt.S = 0;
    ++dt.M;
  }
  if (dt.M >= 60) {
    dt.M = 0;
    ++dt.H;
  }
  if (dt.H >= 24) {
    dt.H = 0;
    ++dt.D;
    // Bug fiel ao SheetJS: recalcula sem opts (perde date1904).
    final nd = _parseDateCode(dt.D.toDouble(), false, false);
    if (nd == null) throw _JsTypeError("Cannot set properties of null (setting 'u')");
    nd
      ..u = dt.u
      ..S = dt.S
      ..M = dt.M
      ..H = dt.H;
    return nd;
  }
  return dt;
}

/// Arredondamento do tempo conforme as partes presentes (fase 2 do eval_fmt).
_DC _roundTime(_DC dt, int bt, int ss0) {
  switch (bt) {
    case 1:
    case 2:
    case 3:
      if (dt.u >= 0.5) {
        dt.u = 0;
        ++dt.S;
      }
      return _carryTime(dt);
    case 4:
      switch (ss0) {
        case 1:
          dt.u = jsRound(dt.u * 10) / 10;
        case 2:
          dt.u = jsRound(dt.u * 100) / 100;
        case 3:
          dt.u = jsRound(dt.u * 1000) / 1000;
      }
      if (dt.u >= 1) {
        dt.u = 0;
        ++dt.S;
      }
      return _carryTime(dt);
  }
  return dt;
}

/// Valor de um token dinâmico (null se estático).
String? _dynValue(_Tok use, int i, _DC? dt, bool pm, double vnum, String? vstr) {
  switch (use.dyn[i]) {
    case _dynDate:
      return _writeDate(use.dcode[i], use.dfmt[i], dt!, use.ss0);
    case _dynGeneral:
      return vstr ?? _generalNum(vnum);
    case _dynText:
      return vstr ?? jsNumToString(vnum);
    case _dynAmPm:
      return pm ? use.pm[i] : use.am[i];
  }
  return null;
}

String _render(_Section sec, int flen, double vnum, String? vstr, bool date1904) {
  final tok = sec.ok;
  var use = tok;
  _DC? dt;
  final ev = tok.events;
  if (ev.isNotEmpty) {
    final first = ev[0];
    if (first == _evDate && vnum < 0) return '';
    dt = _computeDt(vnum, vstr != null, date1904, first == _evB2);
    if (dt == null) {
      if (first != _evALit) return '';
      use = sec.nul;
      if (use.strict) return '';
    }
  }
  final err = use.err;
  if (err != null) throw err;

  // Atalho: seção que é só um token numérico (ex.: "0.00", "#,##0.00",
  // "0%"). A fase 4 do eval_fmt devolve o próprio `ostr` quando o formato não
  // tem ponto, ou quando o `ostr` tem ponto e não mais casas decimais que o
  // formato (e não há expoente). Fora disso segue o caminho geral.
  final single = use.single;
  if (single != null) {
    final double myv;
    final bool myStr;
    if (vnum < 0 && flen > 1) {
      myv = -vnum;
      myStr = false;
    } else {
      myv = vnum;
      myStr = vstr != null;
    }
    final ostr = _writeNum(use.nfmt!, myv, myStr);
    if (!ostr.contains('E')) {
      final fd = single.indexOf('.');
      if (fd < 0) return ostr;
      final od = ostr.indexOf('.');
      if (od >= 0 && ostr.length - od <= single.length - fd) return ostr;
    }
  }

  final n = use.types.length;
  final dyn = use.dyn;
  final dynIdx = use.dynIdx;

  // Sem parte numérica: monta a saída direto, sem copiar listas.
  if (use.nfmt == null) {
    if (n == 0) return '';
    final pm = dt != null && dt.H >= 12; // AM/PM usa a hora antes do arredondamento
    if (dt != null) dt = _roundTime(dt, use.bt, use.ss0);
    final sv = use.vals;
    if (n == 1) return _dynValue(use, 0, dt, pm, vnum, vstr) ?? sv[0];
    // Interpolação com poucas partes é ~3x mais rápida que StringBuffer na VM.
    String p(int i) => dyn[i] == _dynNone ? sv[i] : (_dynValue(use, i, dt, pm, vnum, vstr) ?? sv[i]);
    switch (n) {
      case 2:
        return '${p(0)}${p(1)}';
      case 3:
        return '${p(0)}${p(1)}${p(2)}';
      case 4:
        return '${p(0)}${p(1)}${p(2)}${p(3)}';
      case 5:
        return '${p(0)}${p(1)}${p(2)}${p(3)}${p(4)}';
      case 6:
        return '${p(0)}${p(1)}${p(2)}${p(3)}${p(4)}${p(5)}';
      case 7:
        return '${p(0)}${p(1)}${p(2)}${p(3)}${p(4)}${p(5)}${p(6)}';
      case 8:
        return '${p(0)}${p(1)}${p(2)}${p(3)}${p(4)}${p(5)}${p(6)}${p(7)}';
    }
    final sb = StringBuffer();
    for (var i = 0; i < n; ++i) {
      sb.write(dyn[i] == _dynNone ? sv[i] : _dynValue(use, i, dt, pm, vnum, vstr));
    }
    return sb.toString();
  }

  final vals = List<String>.of(use.vals, growable: false);

  // AM/PM é decidido na tokenização, antes do arredondamento.
  if (dt != null) {
    for (var k = 0; k < dynIdx.length; ++k) {
      final i = dynIdx[k];
      if (dyn[i] == _dynAmPm) vals[i] = dt.H >= 12 ? use.pm[i] : use.am[i];
    }
    dt = _roundTime(dt, use.bt, use.ss0);
  }

  // Fase 3: valores dinâmicos.
  for (var k = 0; k < dynIdx.length; ++k) {
    final i = dynIdx[k];
    switch (dyn[i]) {
      case _dynDate:
        vals[i] = _writeDate(use.dcode[i], use.dfmt[i], dt!, use.ss0);
      case _dynGeneral:
        vals[i] = vstr ?? _generalNum(vnum);
      case _dynText:
        vals[i] = vstr ?? jsNumToString(vnum);
    }
  }

  // Fase 4: número.
  final nf = use.nfmt;
  if (nf != null) {
    final types = List<int>.of(use.types, growable: false);
    final double myv;
    final bool myStr;
    if (vnum < 0 && flen > 1) {
      myv = -vnum;
      myStr = false;
    } else {
      myv = vnum;
      myStr = vstr != null;
    }
    var ostr = _writeNum(nf, myv, myStr);
    if (myv < 0 && n > 0 && types[0] == _tt) {
      ostr = jsSubstr(ostr, 1);
      vals[0] = '-${vals[0]}';
    }
    var jj = ostr.length - 1;
    var decpt = n;
    for (var i = 0; i < n; ++i) {
      if (types[i] != _tt) {
        if (dyn[i] == _dynText && vstr == null) {
          throw _JsTypeError('out[i].v.indexOf is not a function');
        }
        if (vals[i].contains('.')) {
          decpt = i;
          break;
        }
      }
    }
    var lasti = n;
    final hasE = ostr.contains('E');
    if (decpt == n && !hasE) {
      for (var i = n - 1; i >= 0; --i) {
        final t = types[i];
        if (t != _tn && t != _tQ) continue;
        final vl = vals[i].length;
        if (jj >= vl - 1) {
          jj -= vl;
          vals[i] = jsSubstr(ostr, jj + 1, vl);
        } else if (jj < 0) {
          vals[i] = '';
        } else {
          vals[i] = jsSubstr(ostr, 0, jj + 1);
          jj = -1;
        }
        types[i] = _tt;
        lasti = i;
      }
      if (jj >= 0 && lasti < n) vals[lasti] = jsSubstr(ostr, 0, jj + 1) + vals[lasti];
    } else if (decpt != n && !hasE) {
      final dot = ostr.indexOf('.');
      jj = dot - 1;
      for (var i = decpt; i >= 0; --i) {
        final t = types[i];
        if (t != _tn && t != _tQ) continue;
        final v = vals[i];
        final vdot = v.indexOf('.');
        var j = (vdot > -1 && i == decpt) ? vdot - 1 : v.length - 1;
        var vv = jsSubstr(v, j + 1);
        for (; j >= 0; --j) {
          final c = v.codeUnitAt(j);
          if (jj >= 0 && (c == 48 || c == 35)) vv = ostr[jj--] + vv;
        }
        vals[i] = vv;
        types[i] = _tt;
        lasti = i;
      }
      if (jj >= 0 && lasti < n) vals[lasti] = jsSubstr(ostr, 0, jj + 1) + vals[lasti];
      jj = dot + 1;
      for (var i = decpt; i < n; ++i) {
        final t = types[i];
        if (t != _tn && t != _tQ && t != _tLP && i != decpt) continue;
        final v = vals[i];
        final vdot = v.indexOf('.');
        var j = (vdot > -1 && i == decpt) ? vdot + 1 : 0;
        final sb = StringBuffer(jsSubstr(v, 0, j));
        for (; j < v.length; ++j) {
          if (jj < ostr.length) sb.writeCharCode(ostr.codeUnitAt(jj++));
        }
        vals[i] = sb.toString();
        types[i] = _tt;
        lasti = i;
      }
    }
    for (var i = 0; i < n; ++i) {
      final t = types[i];
      if (t != _tn && t != _tQ) continue;
      final neg = flen > 1 && vnum < 0 && i > 0 && vals[i - 1] == '-';
      vals[i] = neg
          ? _writeNum(_numFmt(vals[i]), -vnum, false)
          : _writeNum(_numFmt(vals[i]), vnum, vstr != null);
      types[i] = _tt;
    }
  }
  if (n == 1) return vals[0];
  return vals.join();
}
