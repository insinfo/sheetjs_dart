part of 'ssf.dart';

// ===========================================================================
// Formatação de números (write_num / write_num_flt / write_num_int do SSF).
//
// No SheetJS cada chamada testa ~20 expressões regulares sobre a string do
// formato. Como a escolha do ramo depende só do formato, aqui ela é feita uma
// única vez por string de formato e guardada num "plano" (_FltPlan/_IntPlan),
// com os grupos capturados já extraídos. A execução reproduz o JS à risca.
//
// `isStr` indica que o valor original era uma *string* do JS (ex.: "TRUE" ou
// "12" vindo de uma seção de texto). Nesse caso as operações aritméticas usam
// ToNumber(valor) — como o JS faria por coerção — mas `toFixed` e
// `toExponential` lançam TypeError (string não tem esses métodos), e
// `(val|0) === val` nunca é verdadeiro.
// ===========================================================================

/// Erro equivalente ao `TypeError` do JS em pontos onde o SheetJS quebra.
class _JsTypeError extends Error {
  final String message;
  _JsTypeError(this.message);
  @override
  String toString() => 'TypeError: $message';
}

String _fill(String c, num l) {
  if (!(l > 0)) return '';
  final n = l.ceil();
  return n == 1 ? c : c * n;
}

/// `pad0(v, d)`.
String _pad0(double v, int d) {
  final t = jsNumToString(v);
  return t.length >= d ? t : _fill('0', d - t.length) + t;
}

String _pad0i(int v, int d) {
  final t = v.toString();
  return t.length >= d ? t : _fill('0', d - t.length) + t;
}

/// `pad_(v, d)`: preenche com espaços à esquerda.
String _padSp(double v, int d) {
  final t = jsNumToString(v);
  return t.length >= d ? t : _fill(' ', d - t.length) + t;
}

/// `rpad_(v, d)`: preenche com espaços à direita.
String _rpadSp(double v, int d) {
  final t = jsNumToString(v);
  return t.length >= d ? t : t + _fill(' ', d - t.length);
}

/// `pad0r(v, d)`: arredonda (Math.round) e preenche com zeros.
String _pad0r(double v, int d) => _pad0(jsRound(v), d);

/// `hashq`: remove `#`, troca `?` por espaço.
String _hashq(String str) {
  if (!str.contains('#') && !str.contains('?')) return str;
  final sb = StringBuffer();
  for (var i = 0; i < str.length; ++i) {
    final cc = str.codeUnitAt(i);
    if (cc == 35) continue;
    sb.writeCharCode(cc == 63 ? 32 : cc);
  }
  return sb.toString();
}

/// `rnd(val, d)` como no build publicado 0.20.3:
/// `"" + (Math.round(val * dd) / dd)`.
///
/// Os `bits/` mais novos do repositório arredondam negativos pelo módulo
/// (`sgn * round(sgn * val * dd)`), mas o 0.20.3 publicado não; é ele a
/// referência. Ex.: `format("0.00", -0.125)` dá `"-0.12"` (Math.round leva o
/// meio para +∞).
String _rnd(double val, int d) {
  final dd = jsPow10(d);
  return jsNumToString(jsRound(val * dd) / dd);
}

/// `dec(val, d)`.
double _dec(double val, int d) {
  final frac = val - jsFloor(val);
  final dd = jsPow10(d);
  final r = jsRound(frac * dd);
  if (d < jsNumStrLen(r)) return 0;
  return r;
}

/// `carry(val, d)`.
double _carry(double val, int d) {
  final r = jsRound((val - jsFloor(val)) * jsPow10(d));
  return d < jsNumStrLen(r) ? 1 : 0;
}

/// `flr(val)`.
String _flr(double val) {
  if (val < 2147483647 && val > -2147483648) {
    return jsNumToString(
        (val >= 0 ? toInt32(val) : toInt32(val - 1)).toDouble());
  }
  return jsNumToString(jsFloor(val));
}

/// `commaify(s)`: separador de milhar a cada 3 caracteres, contados da
/// direita (equivale ao laço do JS, que começa em `s.length % 3`).
/// Interpolação é bem mais rápida que StringBuffer para poucos grupos.
String _commaify(String s) {
  final n = s.length;
  if (n <= 3) return s;
  if (n <= 6) return '${s.substring(0, n - 3)},${s.substring(n - 3)}';
  if (n <= 9) {
    return '${s.substring(0, n - 6)},${s.substring(n - 6, n - 3)},${s.substring(n - 3)}';
  }
  if (n <= 12) {
    return '${s.substring(0, n - 9)},${s.substring(n - 9, n - 6)},'
        '${s.substring(n - 6, n - 3)},${s.substring(n - 3)}';
  }
  var j = n % 3;
  final sb = StringBuffer(s.substring(0, j));
  var hasAny = j > 0;
  for (; j != n; j += 3) {
    if (hasAny) sb.writeCharCode(44);
    sb.write(s.substring(j, j + 3));
    hasAny = true;
  }
  return sb.toString();
}

String _strrev(String x) {
  final sb = StringBuffer();
  for (var i = x.length - 1; i >= 0; --i) {
    sb.writeCharCode(x.codeUnitAt(i));
  }
  return sb.toString();
}

/// `SSF_frac(x, D, mixed)`: aproximação por frações contínuas.
List<double> _frac(double x, double dmax, bool mixed) {
  final sgn = x < 0 ? -1.0 : 1.0;
  var b = x * sgn;
  double p2 = 0, p1 = 1, p = 0;
  double q2 = 1, q1 = 0, q = 0;
  var a = jsFloor(b);
  while (q1 < dmax) {
    a = jsFloor(b);
    p = a * p1 + p2;
    q = a * q1 + q2;
    if ((b - a) < 0.00000005) break;
    b = 1 / (b - a);
    p2 = p1;
    p1 = p;
    q2 = q1;
    q1 = q;
  }
  if (q > dmax) {
    if (q1 > dmax) {
      q = q2;
      p = p2;
    } else {
      q = q1;
      p = p1;
    }
  }
  if (!mixed) return [0, sgn * p, q];
  final qq = jsFloor(sgn * p / q);
  return [qq, sgn * p - qq * q, q];
}

// ---------------------------------------------------------------------------
// Planos
// ---------------------------------------------------------------------------

enum _K {
  cm, // termina em ',' (divide por 1000^k)
  pct, // contém '%'
  exp, // contém 'E'
  dollar, // começa com '$'
  zeros, // ^00+$
  hashq, // ^[#?]+$
  frac1, // # ?/N (denominador fixo)
  hash0, // ^#+0+$
  dec1, // ^#*0*\.([0#]+)
  dot, // ^(0*)\.(#*)$
  commaInt, // ^#{1,3},##0(\.?)$
  commaDec, // ^#,##0\.([#0]*0)$
  rec, // reprocessa com outro formato
  dash, // ^([0#]+)(\\?-([0#]+))+$
  phone, // (###) ###-####
  frac2, // ^([#0?]+)( ?)\/( ?)([#0?]+)
  frac3, // ^# ([#0?]+)( ?)\/( ?)([#0?]+)
  digits, // ^[#0?]+$
  fixed, // ^([#0?]+)\.([#0]+)$
  zz000, // ^00,000\.([#0]*0)$
  swComma, // "###,###" "##,###" "#,###"
  recStrip0, // reprocessa e troca ^0. por .
  intDefault, // write_num_int: \.[0#?]*$
  error,
}

class _Plan {
  final _K k;
  String s1 = '', s2 = '', s3 = '', s4 = '';
  int n1 = 0, n2 = 0;
  bool b1 = false;
  _NumFmt? sub; // formato do ramo recursivo
  _NumFmt? sub2;
  Object? err;
  _Plan(this.k);
}

/// Formato numérico (a string `fmt` que chega ao write_num) com planos
/// preparados preguiçosamente para valores inteiros e fracionários.
class _NumFmt {
  final String fmt;
  _Plan? _flt;
  _Plan? _int;
  _NumFmt(this.fmt);
  _Plan get flt => _flt ??= _buildFlt(fmt);
  _Plan get int_ => _int ??= _buildInt(fmt);
}

final Map<String, _NumFmt> _numFmtCache = {};

_NumFmt _numFmt(String fmt) {
  var r = _numFmtCache[fmt];
  if (r == null) {
    if (_numFmtCache.length > 20000) _numFmtCache.clear();
    r = _numFmtCache[fmt] = _NumFmt(fmt);
  }
  return r;
}

final RegExp _reZeros = RegExp(r'^00+$');
final RegExp _reHashQ = RegExp(r'^[#?]+$');
final RegExp _reFrac1 = RegExp(r'# (\?+)( ?)\/( ?)(\d+)');
final RegExp _reHash0 = RegExp(r'^#+0+$');
final RegExp _reDec1 = RegExp(r'^#*0*\.([0#]+)');
final RegExp _reLeadHash = RegExp(r'^#+([0.])');
final RegExp _reDot = RegExp(r'^(0*)\.(#*)$');
final RegExp _reCommaInt = RegExp(r'^#{1,3},##0(\.?)$');
final RegExp _reCommaDec = RegExp(r'^#,##0\.([#0]*0)$');
final RegExp _reCommaStrip = RegExp(r'^#,#*,#0');
final RegExp _reCommaStripR = RegExp(r'^#,#*,');
final RegExp _reDash = RegExp(r'^([0#]+)(\\?-([0#]+))+$');
final RegExp _rePhone = RegExp(r'\(###\) ###\\?-####');
final RegExp _reFrac2 = RegExp(r'^([#0?]+)( ?)\/( ?)([#0?]+)');
final RegExp _reFrac3 = RegExp(r'^# ([#0?]+)( ?)\/( ?)([#0?]+)');
final RegExp _reDigits = RegExp(r'^[#0?]+$');
final RegExp _reFixedF = RegExp(r'^([#0?]+)\.([#0]+)$');
final RegExp _reFixedI = RegExp(r'^([#0]+)\.([#0]+)$');
final RegExp _reZz000 = RegExp(r'^00,000\.([#0]*0)$');
final RegExp _reIntDefault = RegExp(r'\.[0#?]*$');

/// Partes comuns do início de write_num_flt / write_num_int.
_Plan? _buildCommonHead(String fmt) {
  final len = fmt.length;
  if (len > 0 && fmt.codeUnitAt(len - 1) == 44) {
    // write_num_cm: idx-1 pode virar -1 (charCodeAt → NaN), parando o laço.
    var idx = len - 1;
    while (idx - 1 >= 0 && fmt.codeUnitAt(idx - 1) == 44) {
      --idx;
    }
    return _Plan(_K.cm)
      ..sub = _numFmt(fmt.substring(0, idx))
      ..n1 = 3 * (len - idx);
  }
  if (fmt.contains('%')) {
    final sfmt = fmt.replaceAll('%', '');
    return _Plan(_K.pct)
      ..sub = _numFmt(sfmt)
      ..n1 = len - sfmt.length;
  }
  if (fmt.contains('E')) return _Plan(_K.exp)..s1 = fmt;
  return null;
}

_Plan _buildFlt(String fmt) {
  final head = _buildCommonHead(fmt);
  if (head != null) return head;
  if (fmt.isNotEmpty && fmt.codeUnitAt(0) == 36) {
    return _Plan(_K.dollar)
      ..sub = _numFmt(fmt.substring(
          fmt.length > 1 && fmt.codeUnitAt(1) == 32 ? 2 : 1));
  }
  if (_reZeros.hasMatch(fmt)) return _Plan(_K.zeros)..n1 = fmt.length;
  if (_reHashQ.hasMatch(fmt)) return _Plan(_K.hashq)..s1 = fmt;
  var r = _reFrac1.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.frac1)
      ..s1 = r[1]!
      ..s2 = r[2]!
      ..s3 = r[3]!
      ..s4 = r[4]!;
  }
  if (_reHash0.hasMatch(fmt)) {
    return _Plan(_K.hash0)..n1 = fmt.length - fmt.indexOf('0');
  }
  r = _reDec1.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.dec1)
      ..s1 = _hashq(r[1]!)
      ..n1 = r[1]!.length
      ..b1 = fmt.contains('0.');
  }
  final f2 = fmt.replaceFirstMapped(_reLeadHash, (m) => m[1]!);
  r = _reDot.firstMatch(f2);
  if (r != null) {
    return _Plan(_K.dot)
      ..b1 = r[1]!.isNotEmpty
      ..n1 = r[2]!.length;
  }
  if (_reCommaInt.hasMatch(f2)) return _Plan(_K.commaInt);
  r = _reCommaDec.firstMatch(f2);
  if (r != null) return _Plan(_K.commaDec)..n1 = r[1]!.length;
  return _buildTail(f2, true);
}

_Plan _buildInt(String fmt) {
  final head = _buildCommonHead(fmt);
  if (head != null) return head;
  if (fmt.isNotEmpty && fmt.codeUnitAt(0) == 36) {
    return _Plan(_K.dollar)
      ..sub = _numFmt(fmt.substring(
          fmt.length > 1 && fmt.codeUnitAt(1) == 32 ? 2 : 1));
  }
  if (_reZeros.hasMatch(fmt)) return _Plan(_K.zeros)..n1 = fmt.length;
  if (_reHashQ.hasMatch(fmt)) return _Plan(_K.hashq)..s1 = fmt;
  var r = _reFrac1.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.frac1)
      ..s1 = r[1]!
      ..s4 = r[4]!;
  }
  if (_reHash0.hasMatch(fmt)) {
    return _Plan(_K.hash0)..n1 = fmt.length - fmt.indexOf('0');
  }
  r = _reDec1.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.dec1)
      ..s1 = _hashq(r[1]!)
      ..b1 = fmt.contains('0.');
  }
  final f2 = fmt.replaceFirstMapped(_reLeadHash, (m) => m[1]!);
  r = _reDot.firstMatch(f2);
  if (r != null) return _Plan(_K.dot)..b1 = r[1]!.isNotEmpty;
  if (_reCommaInt.hasMatch(f2)) return _Plan(_K.commaInt);
  r = _reCommaDec.firstMatch(f2);
  if (r != null) return _Plan(_K.commaDec)..n1 = r[1]!.length;
  return _buildTail(f2, false);
}

/// Ramos finais, comuns às duas versões (com as pequenas diferenças do JS).
_Plan _buildTail(String fmt, bool flt) {
  if (_reCommaStrip.hasMatch(fmt)) {
    return _Plan(_K.rec)..sub = _numFmt(fmt.replaceFirst(_reCommaStripR, ''));
  }
  if (_reDash.hasMatch(fmt)) {
    return _Plan(_K.dash)
      ..sub = _numFmt(fmt.replaceAll(RegExp(r'[\\-]'), ''))
      ..s1 = _strrev(fmt.replaceAll('\\', ''));
  }
  if (_rePhone.hasMatch(fmt)) return _Plan(_K.phone)..sub = _numFmt('##########');
  var r = _reFrac2.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.frac2)
      ..sub = _numFmt(r[1]!)
      ..s2 = r[2]!
      ..s3 = r[3]!
      ..s4 = r[4]!;
  }
  r = _reFrac3.firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.frac3)
      ..s1 = r[1]!
      ..s2 = r[2]!
      ..s3 = r[3]!
      ..s4 = r[4]!;
  }
  if (_reDigits.hasMatch(fmt)) return _Plan(_K.digits)..s1 = fmt;
  r = (flt ? _reFixedF : _reFixedI).firstMatch(fmt);
  if (r != null) {
    return _Plan(_K.fixed)
      ..s1 = fmt
      ..n1 = r[2]!.length < 10 ? r[2]!.length : 10;
  }
  r = _reZz000.firstMatch(fmt);
  if (r != null) return _Plan(_K.zz000)..n1 = r[1]!.length;
  if (flt) {
    switch (fmt) {
      case '###,##0.00':
        return _Plan(_K.rec)..sub = _numFmt('#,##0.00');
      case '###,###':
      case '##,###':
      case '#,###':
        return _Plan(_K.swComma);
      case '###,###.00':
        return _Plan(_K.recStrip0)..sub = _numFmt('###,##0.00');
      case '#,###.00':
        return _Plan(_K.recStrip0)..sub = _numFmt('#,##0.00');
    }
  } else {
    switch (fmt) {
      case '###,###':
      case '##,###':
      case '#,###':
        return _Plan(_K.swComma);
    }
    if (_reIntDefault.hasMatch(fmt)) {
      final li = fmt.lastIndexOf('.');
      return _Plan(_K.intDefault)
        ..sub = _numFmt(fmt.substring(0, li))
        ..s1 = _hashq(fmt.substring(li));
    }
  }
  return _Plan(_K.error)..err = FormatException('unsupported format |$fmt|');
}

// ---------------------------------------------------------------------------
// Execução
// ---------------------------------------------------------------------------

/// `write_num(type, fmt, val)`.
String _writeNum(_NumFmt nf, double val, bool isStr) {
  if (!isStr && isInt32(val)) return _writeNumInt(nf, val.toInt());
  return _writeNumFlt(nf, val, isStr);
}

/// `write_num_pct` / `write_num_cm` (comuns às duas versões).
String _writeHead(_Plan p, double val) {
  switch (p.k) {
    case _K.cm:
      return _writeNum(p.sub!, val / jsPow10(p.n1), false);
    case _K.pct:
      return _writeNum(p.sub!, val * jsPow10(2 * p.n1), false) +
          _fill('%', p.n1);
    default:
      throw StateError('unreachable');
  }
}

/// Substitui `\.(\d*)$` completando com zeros até [want] casas.
String _padDecimals(String o, int want) {
  final p = o.lastIndexOf('.');
  if (p < 0) return o;
  for (var i = p + 1; i < o.length; ++i) {
    final c = o.codeUnitAt(i);
    if (c < 48 || c > 57) return o;
  }
  final have = o.length - p - 1;
  return want > have ? o + _fill('0', want - have) : o;
}

/// `/([^0])0+$/` → `$1`.
String _stripZerosAfterNonZero(String o) {
  var e = o.length;
  while (e > 0 && o.codeUnitAt(e - 1) == 48) {
    e--;
  }
  if (e == o.length || e == 0) return o;
  return o.substring(0, e);
}

String _fixedBranch(_Plan p, double val) {
  final fmt = p.s1;
  final o = _stripZerosAfterNonZero(jsToFixed(val, p.n1));
  final ri = o.indexOf('.');
  final lres = fmt.indexOf('.') - ri;
  final rres = fmt.length - o.length - lres;
  return _hashq(jsSubstr(fmt, 0, lres) + o + jsSubstr(fmt, fmt.length - rres));
}

String _frac2Branch(_Plan p, double aval, String sign) {
  final r4 = p.s4;
  final ri = r4.length < 7 ? r4.length : 7;
  final ff = _frac(aval, jsPow10(ri) - 1, false);
  var o = sign;
  var oa = _writeNum(p.sub!, ff[1], false);
  if (oa.isNotEmpty && oa.codeUnitAt(oa.length - 1) == 32) {
    oa = '${oa.substring(0, oa.length - 1)}0';
  }
  o += '$oa${p.s2}/${p.s3}';
  oa = _rpadSp(ff[2], ri);
  if (oa.length < r4.length) {
    oa = _hashq(jsSubstr(r4, r4.length - oa.length)) + oa;
  }
  return o + oa;
}

String _frac3Branch(_Plan p, double aval, String sign) {
  final l1 = p.s1.length, l4 = p.s4.length;
  var ri = l1 > l4 ? l1 : l4;
  if (ri > 7) ri = 7;
  final ff = _frac(aval, jsPow10(ri) - 1, true);
  // ff[0] || (ff[1] ? "" : "0")  — 0 e NaN são "falsy"
  final f0 = ff[0], f1 = ff[1];
  final f1Truthy = f1 != 0 && !f1.isNaN;
  final lead = (f0 != 0 && !f0.isNaN) ? jsNumToString(f0) : (f1Truthy ? '' : '0');
  return '$sign$lead ${f1Truthy ? '${_padSp(f1, ri)}${p.s2}/${p.s3}${_rpadSp(ff[2], ri)}' : _fill(' ', 2 * ri + 1 + p.s2.length + p.s3.length)}';
}

String _dashBranch(_Plan p, String inner) {
  final o = _strrev(inner);
  var ri = 0;
  final t = p.s1; // já invertido
  final sb = StringBuffer();
  for (var i = 0; i < t.length; ++i) {
    final c = t.codeUnitAt(i);
    if (c == 48 || c == 35) {
      if (ri < o.length) {
        sb.writeCharCode(o.codeUnitAt(ri++));
      } else if (c == 48) {
        sb.writeCharCode(48);
      }
    } else {
      sb.writeCharCode(c);
    }
  }
  return _strrev(sb.toString());
}

String _phoneBranch(String o) =>
    '(${jsSubstr(o, 0, 3)}) ${jsSubstr(o, 3, 3)}-${jsSubstr(o, 6)}';

final RegExp _reZz1 = RegExp(r'^\d,\d{3}$');
final RegExp _reAllDigits = RegExp(r'^\d*$');

String _zz000Fix(String s) {
  if (_reZz1.hasMatch(s)) s = '0$s';
  if (_reAllDigits.hasMatch(s)) {
    s = '00,${s.length < 3 ? _pad0i(0, 3 - s.length) : ''}$s';
  }
  return s;
}

/// `write_num_flt(type, fmt, val)`.
String _writeNumFlt(_NumFmt nf, double val, bool isStr) {
  final p = nf.flt;
  final aval = val.abs();
  final sign = val < 0 ? '-' : '';
  switch (p.k) {
    case _K.cm:
    case _K.pct:
      return _writeHead(p, val);
    case _K.exp:
      return _writeNumExp(p.s1, val, isStr, true);
    case _K.dollar:
      return '\$${_writeNumFlt(p.sub!, val, isStr)}';
    case _K.zeros:
      return sign + _pad0r(aval, p.n1);
    case _K.hashq:
      var o = _pad0r(val, 0);
      if (o == '0') o = '';
      final fmt = p.s1;
      return o.length > fmt.length
          ? o
          : _hashq(fmt.substring(0, fmt.length - o.length)) + o;
    case _K.frac1:
      // write_num_f1
      final den = double.parse(p.s4);
      final rr = jsRound(aval * den);
      final base = jsFloor(rr / den);
      final myn = rr - base * den;
      return '$sign${base == 0 ? '' : jsNumToString(base)} ${myn == 0 ? _fill(' ', p.s1.length + 1 + p.s4.length) : '${_padSp(myn, p.s1.length)}${p.s2}/${p.s3}${_pad0(den, p.s4.length)}'}';
    case _K.hash0:
      return sign + _pad0r(aval, p.n1);
    case _K.dec1:
      var o = _rnd(val, p.n1);
      final hq = p.s1;
      if (!o.contains('.')) o = '$o.$hq';
      if (o.endsWith('.')) o = o + hq;
      o = _padDecimals(o, hq.length);
      return p.b1 || !o.startsWith('0.') ? o : o.substring(1);
    case _K.dot:
      var o = _rnd(aval, p.n1);
      // .replace(/\.(\d*[1-9])0*$/,".$1")
      final pi = o.lastIndexOf('.');
      if (pi >= 0) {
        var allDigits = true, nonZero = false;
        for (var i = pi + 1; i < o.length; ++i) {
          final c = o.codeUnitAt(i);
          if (c < 48 || c > 57) {
            allDigits = false;
            break;
          }
          if (c != 48) nonZero = true;
        }
        if (allDigits && nonZero) {
          var e = o.length;
          while (o.codeUnitAt(e - 1) == 48) {
            e--;
          }
          o = o.substring(0, e);
        }
      }
      // .replace(/^(-?\d*)$/,"$1.")
      if (_isOptMinusDigits(o)) o = '$o.';
      // .replace(/^0\./, r[1].length ? "0." : ".")
      if (!p.b1 && o.startsWith('0.')) o = o.substring(1);
      return sign + o;
    case _K.commaInt:
      return sign + _commaify(_pad0r(aval, 0));
    case _K.commaDec:
      if (val < 0) return '-${_writeNumFlt(nf, -val, false)}';
      final n = p.n1;
      if (val < 4503599627370496 && n <= 15) {
        // Caminho rápido (val finito, >= 0): `carry` e `dec` calculam o mesmo
        // `r = Math.round(frac * 10^n)`; há vai-um quando r tem mais de n
        // dígitos, isto é, r >= 10^n (r é inteiro, 0 <= r <= 10^n).
        final fl = jsFloor(val);
        final r = jsRound((val - fl) * jsPow10(n));
        final over = r >= jsPow10(n);
        final ip = fl.toInt() + (over ? 1 : 0);
        return '${_commaify(ip.toString())}.${over ? _fill('0', n) : _pad0i(r.toInt(), n)}';
      }
      return '${_commaify(jsNumToString(jsFloor(val) + _carry(val, n)))}.${_pad0(_dec(val, n), n)}';
    case _K.rec:
      return _writeNumFlt(p.sub!, val, isStr);
    case _K.dash:
      return _dashBranch(p, _writeNumFlt(p.sub!, val, isStr));
    case _K.phone:
      return _phoneBranch(_writeNumFlt(p.sub!, val, isStr));
    case _K.frac2:
      return _frac2Branch(p, aval, sign);
    case _K.frac3:
      return _frac3Branch(p, aval, sign);
    case _K.digits:
      final o = _pad0r(val, 0);
      final fmt = p.s1;
      if (fmt.length <= o.length) return o;
      return _hashq(fmt.substring(0, fmt.length - o.length)) + o;
    case _K.fixed:
      if (isStr) throw _JsTypeError('val.toFixed is not a function');
      return _fixedBranch(p, val);
    case _K.zz000:
      if (val < 0) return '-${_writeNumFlt(nf, -val, false)}';
      final ri = _dec(val, p.n1);
      return '${_zz000Fix(_commaify(_flr(val)))}.${_pad0(ri, p.n1)}';
    case _K.swComma:
      final x = _commaify(_pad0r(aval, 0));
      return x != '0' ? sign + x : '';
    case _K.recStrip0:
      final o = _writeNumFlt(p.sub!, val, isStr);
      return o.startsWith('0.') ? o.substring(1) : o;
    case _K.intDefault:
    case _K.error:
      throw p.err ?? StateError('unreachable');
  }
}

bool _isOptMinusDigits(String o) {
  var i = 0;
  if (o.isNotEmpty && o.codeUnitAt(0) == 45) i = 1;
  for (; i < o.length; ++i) {
    final c = o.codeUnitAt(i);
    if (c < 48 || c > 57) return false;
  }
  return true;
}

/// `write_num_int(type, fmt, val)` para inteiros de 32 bits.
String _writeNumInt(_NumFmt nf, int val) {
  final p = nf.int_;
  final aval = val.abs();
  final sign = val < 0 ? '-' : '';
  switch (p.k) {
    case _K.cm:
    case _K.pct:
      return _writeHead(p, val.toDouble());
    case _K.exp:
      return _writeNumExp(p.s1, val.toDouble(), false, false);
    case _K.dollar:
      return '\$${_writeNumInt(p.sub!, val)}';
    case _K.zeros:
      return sign + _pad0i(aval, p.n1);
    case _K.hashq:
      final o = val == 0 ? '' : val.toString();
      final fmt = p.s1;
      return o.length > fmt.length
          ? o
          : _hashq(fmt.substring(0, fmt.length - o.length)) + o;
    case _K.frac1:
      // write_num_f2
      return '$sign${aval == 0 ? '' : aval.toString()}${_fill(' ', p.s1.length + 2 + p.s4.length)}';
    case _K.hash0:
      return sign + _pad0i(aval, p.n1);
    case _K.dec1:
      final o = '$val.${p.s1}';
      return p.b1 || !o.startsWith('0.') ? o : o.substring(1);
    case _K.dot:
      var o = '$aval.';
      if (!p.b1 && o.startsWith('0.')) o = o.substring(1);
      return sign + o;
    case _K.commaInt:
      return sign + _commaify(aval.toString());
    case _K.commaDec:
      if (val < 0) return '-${_writeNumInt(nf, -val)}';
      return '${_commaify(val.toString())}.${_fill('0', p.n1)}';
    case _K.rec:
      return _writeNumInt(p.sub!, val);
    case _K.dash:
      return _dashBranch(p, _writeNumInt(p.sub!, val));
    case _K.phone:
      return _phoneBranch(_writeNumInt(p.sub!, val));
    case _K.frac2:
      return _frac2Branch(p, aval.toDouble(), sign);
    case _K.frac3:
      return _frac3Branch(p, aval.toDouble(), sign);
    case _K.digits:
      final o = val.toString();
      final fmt = p.s1;
      if (fmt.length <= o.length) return o;
      return _hashq(fmt.substring(0, fmt.length - o.length)) + o;
    case _K.fixed:
      return _fixedBranch(p, val.toDouble());
    case _K.zz000:
      if (val < 0) return '-${_writeNumInt(nf, -val)}';
      return '${_zz000Fix(_commaify(val.toString()))}.${_pad0i(0, p.n1)}';
    case _K.swComma:
      final x = _commaify(aval.toString());
      return x != '0' ? sign + x : '';
    case _K.intDefault:
      return _writeNumInt(p.sub!, val) + p.s1;
    case _K.recStrip0:
    case _K.error:
      throw p.err ?? StateError('unreachable');
  }
}

final RegExp _reEng = RegExp(r'^#+0.0E\+0$');
final RegExp _reLead0 = RegExp(r'^0+([1-9])');
final RegExp _reLead0dot = RegExp(r'^0+\.');
final RegExp _reMant = RegExp(r'^([+-]?)(\d*)\.(\d*)[Ee]');
final RegExp _reE00 = RegExp(r'E\+00$');
final RegExp _reE1digit = RegExp(r'e[+-]\d$');

/// `write_num_exp` ([flt] = true) e `write_num_exp2` ([flt] = false).
String _writeNumExp(String fmt, double val, bool isStr, bool flt) {
  String o;
  final idx = fmt.indexOf('E') - fmt.indexOf('.') - 1;
  if (_reEng.hasMatch(fmt)) {
    if (val == 0) return '0.0E+0';
    if (val < 0) return '-${_writeNumExp(fmt, -val, false, flt)}';
    var period = fmt.indexOf('.').toDouble();
    if (period == -1) period = fmt.indexOf('E').toDouble();
    var ee = jsFloor(jsLog(val) * jsLog10e).remainder(period);
    if (ee < 0) ee += period;
    final q = val / jsPow10(ee);
    o = jsToPrecision(q, idx + 1 + (period + ee).remainder(period));
    if (!o.contains('e')) {
      final fakee = jsFloor(jsLog(val) * jsLog10e);
      if (!o.contains('.')) {
        o = '${jsSubstr(o, 0, 1)}.${jsSubstr(o, 1)}E+${jsNumToString(fakee - o.length + ee)}';
      } else {
        o += 'E+${jsNumToString(fakee - ee)}';
      }
      if (flt) {
        final per = period.toInt();
        while (o.startsWith('0.')) {
          o = '${o[0]}${jsSubstr(o, 2, per)}.${jsSubstr(o, 2 + per)}';
          o = o
              .replaceFirstMapped(_reLead0, (m) => m[1]!)
              .replaceFirst(_reLead0dot, '0.');
        }
      }
      o = o.replaceFirst('+-', '-');
    }
    o = o.replaceFirstMapped(_reMant, (m) {
      final a = (period + ee).remainder(period);
      final m3 = m[3]!;
      return '${m[1]}${m[2]}${jsSubstr(m3, 0, a.isNaN ? 0 : a.toInt())}.${ee.isNaN ? m3 : jsSubstr(m3, ee.toInt())}E';
    });
  } else {
    if (isStr) throw _JsTypeError('val.toExponential is not a function');
    o = jsToExponential(val, idx);
  }
  if (_reE00.hasMatch(fmt) && _reE1digit.hasMatch(o)) {
    o = '${o.substring(0, o.length - 1)}0${o[o.length - 1]}';
  }
  if (fmt.contains('E-') && o.contains('e+')) o = o.replaceFirst('e+', 'e');
  return o.replaceFirst('e', 'E');
}
