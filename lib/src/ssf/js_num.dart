/// Pure-Dart emulation of the JavaScript numeric conversions used by
/// SheetJS's SSF.
///
/// The goal is to reproduce *bit for bit* what V8 produces:
///
/// * `Number.prototype.toString`, `toFixed`, `toPrecision`, `toExponential`:
///   the Dart VM uses the same library (double-conversion) as V8, so it is
///   enough to fix the differences in convention (`1.0` → `"1"`, `-0` → `"0"`,
///   accepted digit ranges). Outside Dart's range (e.g. `toFixed(30)`) we use
///   an exact implementation based on [BigInt].
/// * `Math.round` (rounds half toward +∞, unlike `double.round`).
/// * `Math.log`: V8 uses fdlibm's `log`, which differs by 1 ulp from the libc
///   `log` for some values, which changes `Math.floor(Math.log(x)*Math.LOG10E)`
///   near powers of 10. That is why fdlibm is ported here.
/// * `Math.pow(10, n)`: V8 does not return the correct power for some `n`
///   (e.g. `Math.pow(10, 23) === 1e23` but `Math.pow(10, 26)` is not `1e26`);
///   we use a table generated in V8 itself (Node 22).
/// * `Number(string)` (ToNumber) for strings.
///
/// Depends only on `dart:math` and `dart:typed_data`, so it also works on the
/// web.
library;

import 'dart:typed_data';

/// `Math.LOG10E`.
const double jsLog10e = 0.4342944819032518;

/// `true` if `(x|0) === x` in JS, i.e. [x] is a signed 32-bit integer
/// (including `-0`, since `-0 === 0`).
bool isInt32(double x) =>
    x >= -2147483648.0 && x <= 2147483647.0 && x == x.truncateToDouble();

/// `ToInt32(x)` (JS's `x|0`).
int toInt32(double x) {
  if (!x.isFinite) return 0;
  if (x >= -2147483648.0 && x <= 2147483647.0) return x.truncate();
  // Redução módulo 2^32 (só ocorre em entradas absurdas).
  final t = x.truncateToDouble();
  var m = t - (t / 4294967296.0).floorToDouble() * 4294967296.0;
  if (m >= 2147483648.0) m -= 4294967296.0;
  return m.toInt();
}

/// `Number.prototype.toString()` (ToString applied to a number).
///
/// Fast path (avoiding the native conversion, which costs ~250 ns): safe
/// integers and "short" decimals. It searches for the smallest number of
/// decimal places `d` such that `n / 10^d` maps back exactly to `x`; with the
/// decimal grid much wider than the ulp of `x`, that `n` is unique and is
/// exactly the shortest form JS prints. Otherwise it falls back to the native
/// conversion (identical to V8's).
String jsNumToString(double x) {
  if (x == 0) return '0'; // cobre -0
  if (x > -9007199254740992.0 && x < 9007199254740992.0) {
    if (x == x.truncateToDouble()) return x.toInt().toString();
    final s = _fastDecimal(x);
    if (s != null) return s;
  }
  return jsNumToStringSlow(x);
}

/// [jsNumToString] always via the native conversion (reference for tests).
String jsNumToStringSlow(double x) {
  if (x == 0) return '0';
  final s = x.toString();
  // No VM, doubles inteiros saem com ".0" (ex.: 1e20 → "100000000000000000000.0").
  if (s.length > 2 &&
      s.codeUnitAt(s.length - 1) == 0x30 &&
      s.codeUnitAt(s.length - 2) == 0x2E) {
    return s.substring(0, s.length - 2);
  }
  return s;
}

/// Short decimal form of a non-integer x with 1e-6 <= |x| < 2^53, or null.
String? _fastDecimal(double x) {
  final ax = x < 0 ? -x : x;
  if (ax < 1e-6) return null; // o JS usaria notação exponencial
  // p·ulp(ax) <= 0.25 garante unicidade e arredondamento correto de n.
  final lim = 0.25 / (ax * 2.220446049250313e-16);
  var p = 1.0;
  for (var d = 1; d <= 17; d++) {
    p *= 10;
    if (p > lim) return null;
    final n = (ax * p).roundToDouble();
    if (n / p == ax) {
      if (n >= 9007199254740992.0) return null;
      return _fmtScaled(n.toInt(), d, x < 0);
    }
  }
  return null;
}

/// Writes `n / 10^d` (n an integer >= 0) in fixed notation, without exponent.
String _fmtScaled(int n, int d, bool neg) {
  final s = n.toString();
  String r;
  if (d == 0) {
    r = s;
  } else if (s.length > d) {
    r = '${s.substring(0, s.length - d)}.${s.substring(s.length - d)}';
  } else {
    r = '0.${'0' * (d - s.length)}$s';
  }
  return neg ? '-$r' : r;
}

const double _splitter = 134217729.0; // 2^27 + 1 (Veltkamp)

/// Exact error of the product `a*b` (p = fl(a*b)): a*b = p + error (Dekker).
/// Valid without FMA; Dart (VM and JS) does not fuse multiplication and
/// addition.
double _twoProdErr(double a, double b, double p) {
  var t = _splitter * a;
  final ah = t - (t - a);
  final al = a - ah;
  t = _splitter * b;
  final bh = t - (t - b);
  final bl = b - bh;
  return ((ah * bh - p) + ah * bl + al * bh) + al * bl;
}

/// `round_half_up(ax · 10^k)` computed *exactly* (as V8's `toFixed` and
/// `toPrecision` do), for `ax >= 1e-200`, `0 <= k <= 22` and a result less
/// than 2^52. Returns -1 outside that range.
double roundScaledExact(double ax, int k) {
  if (k < 0 || k > 22 || !(ax >= 1e-200)) return -1;
  final m = _pow10[k];
  final p = ax * m;
  if (!(p < 4503599627370496.0)) return -1;
  final err = _twoProdErr(ax, m, p);
  final f = p.floorToDouble();
  final fp = p - f; // exato
  // ax·10^k = f + fp + err (exato); fp - 0.5 e fp + 0.5 também são exatos.
  if (fp - 0.5 >= -err) return f + 1;
  if (fp + 0.5 < -err) return f - 1;
  return f;
}

/// `x.toPrecision(p)` already without trailing zeros (or a dangling point),
/// in fixed notation only. [eGuess] is an estimate of `floor(log10|x|)`.
/// Returns null if JS would use exponential notation or if the value leaves
/// the exact range.
String? toPrecisionStrippedFast(double x, int p, int eGuess) {
  if (p < 1 || p > 15 || !x.isFinite || x == 0) return null;
  final ax = x < 0 ? -x : x;
  var e = eGuess;
  for (var tries = 0; tries < 4; tries++) {
    final k = p - 1 - e;
    final nd = roundScaledExact(ax, k);
    if (nd < 0) return null;
    if (nd >= _pow10[p]) {
      e++;
      continue;
    }
    if (nd < _pow10[p - 1]) {
      e--;
      continue;
    }
    if (e < -6 || e >= p) return null;
    var n = nd.toInt();
    var d = k;
    while (d > 0 && n % 10 == 0) {
      n ~/= 10;
      d--;
    }
    return _fmtScaled(n, d, x < 0);
  }
  return null;
}

/// `SSF_normalize_xl_unsafe(v)`: rounds to 16 significant digits
/// (`toPrecision(16)`) and truncates the text to 15 digits (or 15 decimal
/// places, if it starts with `0.`), converting it back to a number. Exact fast
/// path for `1e-6 <= v < 1e15`; the rest uses the text version
/// ([jsNormalizeXlSlow]).
double jsNormalizeXl(double v) {
  if (v == v.truncateToDouble() && v.abs() < 1e15) return v;
  if (v >= 1e-6 && v < 1e15) {
    final r = _normalizeFast(v);
    if (r != null) return r;
  }
  return jsNormalizeXlSlow(v);
}

double? _normalizeFast(double v) {
  int e;
  if (v >= 1) {
    e = 0;
    while (e < 15 && v >= _pow10[e + 1]) {
      e++;
    }
    if (e > 14) return null;
  } else {
    e = -1;
  }
  for (var tries = 0; tries < 8; tries++) {
    if (e < -6) return null; // toPrecision usaria expoente
    final k = 15 - e; // v·10^k ∈ [1e15, 1e16)
    final m = _pow10[k];
    final p = v * m;
    final err = _twoProdErr(v, m, p);
    final big = p.floorToDouble(); // P
    final fp = p - big;
    final adj = (fp - 0.5 >= -err) ? 1 : ((fp + 0.5 < -err) ? -1 : 0);
    // n16 = P + adj (pode não caber exato em double; tratamos à parte)
    if (big > 1e16 || (big == 1e16 && adj >= 0)) {
      // "vai-um" para 10^(e+1): o texto vira 1000...0
      final ne = e + 1;
      return ne >= 0 ? _pow10[ne] : 1 / _pow10[-ne];
    }
    if (big + adj < 1e15) {
      // e estimado alto demais (só para v < 1)
      if (v >= 1) return null;
      e--;
      continue;
    }
    final drop = e >= 0 ? 1 : -e; // algarismos cortados pelo slice
    final dd = _pow10[drop];
    var a = (big / dd).floorToDouble();
    var b = big - a * dd;
    if (b < 0) {
      a -= 1;
      b += dd;
    } else if (b >= dd) {
      a += 1;
      b -= dd;
    }
    final t = b + adj;
    if (t >= dd) {
      a += 1;
    } else if (t < 0) {
      a -= 1;
    }
    return a / _pow10[k - drop];
  }
  return null;
}

/// Literal, text-based version of `SSF_normalize_xl_unsafe` (reference).
double jsNormalizeXlSlow(double v) {
  final s = jsToPrecision(v, 16);
  final ei = s.indexOf('e');
  if (ei > -1) {
    var m = s.substring(0, ei);
    m = m.contains('.')
        ? jsSubstr(m, 0, m.startsWith('0.') ? 17 : 16)
        : jsSubstr(m, 0, 15) + ('0' * (m.length - 15 > 0 ? m.length - 15 : 0));
    // O JS devolve string aqui; o uso posterior converte com ToNumber.
    return jsStringToNumber(m + s.substring(ei));
  }
  final n = s.contains('.')
      ? jsSubstr(s, 0, s.startsWith('0.') ? 17 : 16)
      : jsSubstr(s, 0, 15) + ('0' * (s.length - 15 > 0 ? s.length - 15 : 0));
  return jsStringToNumber(n);
}

/// Length of `"" + r` for a number that is already an integer (avoids
/// allocating a string on the common path).
int jsNumStrLen(double r) {
  if (r >= 0 && r < 1e15 && r == r.truncateToDouble()) {
    if (r < 10) return 1;
    var n = 1;
    var p = 10.0;
    while (r >= p) {
      n++;
      p *= 10;
    }
    return n;
  }
  return jsNumToString(r).length;
}

/// `Math.round(x)`: rounds half toward +∞ and preserves `-0`.
double jsRound(double x) {
  if (!x.isFinite) return x;
  final f = x.floorToDouble();
  final r = (x - f >= 0.5) ? f + 1.0 : f;
  if (r == 0 && (x < 0 || x.isNegative)) return -0.0;
  return r;
}

/// `Math.floor(x)`.
double jsFloor(double x) => x.isFinite ? x.floorToDouble() : x;

/// `ToIntegerOrInfinity` applied to a numeric argument.
double _toIntegerOrInf(double d) {
  if (d.isNaN) return 0;
  if (!d.isFinite) return d;
  return d.truncateToDouble();
}

/// `Number.prototype.toFixed(f)`.
String jsToFixed(double x, num fractionDigits) {
  final f = _toIntegerOrInf(fractionDigits.toDouble());
  if (!f.isFinite || f < 0 || f > 100) {
    throw RangeError('toFixed() digits argument must be between 0 and 100');
  }
  if (!x.isFinite) return jsNumToString(x);
  if (x.abs() >= 1e21) return jsNumToString(x);
  if (x == 0) x = 0.0; // JS não imprime o sinal de -0
  final fi = f.toInt();
  if (fi <= 20) return x.toStringAsFixed(fi);
  return _exactFixed(x, fi);
}

/// `Number.prototype.toPrecision(p)`.
String jsToPrecision(double x, num precision) {
  final p = _toIntegerOrInf(precision.toDouble());
  if (!x.isFinite) return jsNumToString(x);
  if (!p.isFinite || p < 1 || p > 100) {
    throw RangeError('toPrecision() argument must be between 1 and 100');
  }
  if (x == 0) x = 0.0;
  final pi = p.toInt();
  if (pi <= 21) return x.toStringAsPrecision(pi);
  return _exactPrecision(x, pi, false);
}

/// `Number.prototype.toExponential(f)`.
String jsToExponential(double x, num fractionDigits) {
  final f = _toIntegerOrInf(fractionDigits.toDouble());
  if (!x.isFinite) return jsNumToString(x);
  if (!f.isFinite || f < 0 || f > 100) {
    throw RangeError('toExponential() argument must be between 0 and 100');
  }
  if (x == 0) x = 0.0;
  final fi = f.toInt();
  if (fi <= 20) return x.toStringAsExponential(fi);
  return _exactPrecision(x, fi + 1, true);
}

// ---------------------------------------------------------------------------
// Conversões exatas (BigInt) para quantidades de dígitos fora da faixa do Dart.
// Regra do ECMAScript: em empate, escolhe-se o maior n (meio para cima).
// ---------------------------------------------------------------------------

final ByteData _bd = ByteData(8);

// Acesso rápido às palavras de 32 bits de um double (views sobre o mesmo
// buffer; a ordem dos bytes é detectada uma vez).
final Float64List _f64 = Float64List(1);
final Uint32List _u32 = Uint32List.view(_f64.buffer);
final int _hiIdx = () {
  _f64[0] = 1.0;
  return _u32[1] == 0x3ff00000 ? 1 : 0;
}();
final int _loIdx = 1 - _hiIdx;

/// Decomposes a finite x > 0 into m·2^q (m an integer).
(BigInt, int) _decompose(double x) {
  _bd.setFloat64(0, x);
  final hi = _bd.getUint32(0);
  final lo = _bd.getUint32(4);
  final e = (hi >> 20) & 0x7ff;
  var m = (BigInt.from(hi & 0xfffff) << 32) | BigInt.from(lo);
  int q;
  if (e == 0) {
    q = -1074;
  } else {
    m += BigInt.one << 52;
    q = e - 1075;
  }
  return (m, q);
}

/// round_half_up(x · 10^k) for x > 0.
BigInt _roundScaled(BigInt m, int q, int k) {
  var num = m;
  var den = BigInt.one;
  if (k >= 0) {
    num *= BigInt.from(10).pow(k);
  } else {
    den *= BigInt.from(10).pow(-k);
  }
  if (q >= 0) {
    num <<= q;
  } else {
    den <<= -q;
  }
  return (num * BigInt.two + den) ~/ (den * BigInt.two);
}

/// Compares m·2^q with 10^e: -1, 0, 1.
int _cmpPow10(BigInt m, int q, int e) {
  var a = m;
  var b = BigInt.one;
  if (q >= 0) {
    a <<= q;
  } else {
    b <<= -q;
  }
  if (e >= 0) {
    b *= BigInt.from(10).pow(e);
  } else {
    a *= BigInt.from(10).pow(-e);
  }
  return a.compareTo(b);
}

String _exactFixed(double x, int f) {
  final neg = x < 0;
  if (neg) x = -x;
  String s;
  if (x == 0) {
    s = '0';
  } else {
    final (m, q) = _decompose(x);
    s = _roundScaled(m, q, f).toString();
  }
  if (f > 0) {
    if (s.length <= f) s = '0' * (f + 1 - s.length) + s;
    s = '${s.substring(0, s.length - f)}.${s.substring(s.length - f)}';
  }
  return neg ? '-$s' : s;
}

String _exactPrecision(double x, int p, bool forceExp) {
  final neg = x < 0;
  if (neg) x = -x;
  String digits;
  int e;
  if (x == 0) {
    digits = '0' * p;
    e = 0;
  } else {
    final (m, q) = _decompose(x);
    e = (_fdlibmLog(x) * jsLog10e).floor();
    while (_cmpPow10(m, q, e) < 0) {
      e--;
    }
    while (_cmpPow10(m, q, e + 1) >= 0) {
      e++;
    }
    var n = _roundScaled(m, q, p - 1 - e);
    if (n >= BigInt.from(10).pow(p)) {
      e++;
      n = _roundScaled(m, q, p - 1 - e);
    }
    digits = n.toString();
  }
  String s;
  if (forceExp || e < -6 || e >= p) {
    s = digits[0];
    if (p > 1) s += '.${digits.substring(1)}';
    s += 'e${e >= 0 ? '+' : '-'}${e.abs()}';
  } else if (e >= 0) {
    s = digits.substring(0, e + 1);
    if (p > e + 1) s += '.${digits.substring(e + 1)}';
  } else {
    s = '0.${'0' * (-e - 1)}$digits';
  }
  return neg ? '-$s' : s;
}

// ---------------------------------------------------------------------------
// Math.log (fdlibm e_log.c, idêntico ao base::ieee754::log do V8)
// ---------------------------------------------------------------------------

const double _ln2Hi = 6.93147180369123816490e-01;
const double _ln2Lo = 1.90821492927058770002e-10;
const double _two54 = 1.80143985094819840000e+16;
const double _lg1 = 6.666666666666735130e-01;
const double _lg2 = 3.999999999940941908e-01;
const double _lg3 = 2.857142874366239149e-01;
const double _lg4 = 2.222219843214978396e-01;
const double _lg5 = 1.818357216161805012e-01;
const double _lg6 = 1.531383769920937332e-01;
const double _lg7 = 1.479819860511658591e-01;

/// `Math.log(x)` exactly as in V8.
double jsLog(double x) => _fdlibmLog(x);

/// `Math.floor(Math.log(ax) * Math.LOG10E)` for `ax > 0`, as in V8.
///
/// Shortcut: the floating-point error of the computation is ~3e-15 (absolute)
/// for |log10| <= 10, so the result can only differ from the exact floor near
/// (within 1e-13 relative) a power of 10. Away from them we use exact
/// comparisons against the table; near them, the literal computation with
/// fdlibm's log.
int jsFloorLog10(double ax) {
  if (ax >= 1 && ax < 1e10) {
    var e = 0;
    while (ax >= _pow10[e + 1]) {
      e++;
    }
    if (ax > _pow10[e] * (1 + 1e-13) && ax < _pow10[e + 1] * (1 - 1e-13)) return e;
  } else if (ax < 1 && ax >= 1e-5) {
    var prev = ax;
    for (var k = 1; k <= 6; k++) {
      final p = ax * _pow10[k];
      if (p >= 1) {
        if (p > 1 + 1e-12 && prev < 1 - 1e-12) return -k;
        break;
      }
      prev = p;
    }
  }
  return (_fdlibmLog(ax) * jsLog10e).floorToDouble().toInt();
}

double _fdlibmLog(double x) {
  final f64 = _f64, u32 = _u32, hiI = _hiIdx;
  f64[0] = x;
  var hx = u32[hiI].toSigned(32);
  final lx = u32[_loIdx];
  var k = 0;
  if (hx < 0x00100000) {
    // x < 2^-1022
    if (((hx & 0x7fffffff) | lx) == 0) return double.negativeInfinity;
    if (hx < 0) return double.nan;
    k -= 54;
    x *= _two54; // subnormal: escala para cima
    f64[0] = x;
    hx = u32[hiI].toSigned(32);
  }
  if (hx >= 0x7ff00000) return x + x;
  k += (hx >> 20) - 1023;
  hx &= 0x000fffff;
  var i = (hx + 0x95f64) & 0x100000;
  // normaliza x ou x/2
  f64[0] = x;
  u32[hiI] = hx | (i ^ 0x3ff00000);
  x = f64[0];
  k += i >> 20;
  final f = x - 1.0;
  if ((0x000fffff & (2 + hx)) < 3) {
    // -2^-20 <= f < 2^-20
    if (f == 0) {
      if (k == 0) return 0.0;
      final dk = k.toDouble();
      return dk * _ln2Hi + dk * _ln2Lo;
    }
    final r = f * f * (0.5 - 0.33333333333333333 * f);
    if (k == 0) return f - r;
    final dk = k.toDouble();
    return dk * _ln2Hi - ((r - dk * _ln2Lo) - f);
  }
  final s = f / (2.0 + f);
  final dk = k.toDouble();
  final z = s * s;
  i = hx - 0x6147a;
  final w = z * z;
  final j = 0x6b851 - hx;
  final t1 = w * (_lg2 + w * (_lg4 + w * _lg6));
  final t2 = z * (_lg1 + w * (_lg3 + w * (_lg5 + w * _lg7)));
  i |= j;
  final r = t2 + t1;
  if (i > 0) {
    final hfsq = 0.5 * f * f;
    if (k == 0) return f - (hfsq - s * (hfsq + r));
    return dk * _ln2Hi - ((hfsq - (s * (hfsq + r) + dk * _ln2Lo)) - f);
  }
  if (k == 0) return f - s * (f - r);
  return dk * _ln2Hi - ((s * (f - r) - dk * _ln2Lo) - f);
}

// ---------------------------------------------------------------------------
// Math.pow(10, n)
// ---------------------------------------------------------------------------

/// `Math.pow(10, n)` as in V8 (n an integer; NaN → NaN; n > 308 → Infinity;
/// n < 0 falls back to `1/10^-n`, which SSF does not use).
double jsPow10(num n) {
  final d = n.toDouble();
  if (d.isNaN) return double.nan;
  if (d >= 0 && d <= 308 && d == d.truncateToDouble()) return _pow10[d.toInt()];
  if (d > 308) return double.infinity;
  if (d == double.negativeInfinity) return 0.0;
  if (d < 0 && d >= -308 && d == d.truncateToDouble()) return 1 / _pow10[-d.toInt()];
  throw UnsupportedError('jsPow10($n)');
}

/// Table generated with `String(Math.pow(10, i))` in Node 22 (V8).
const List<double> _pow10 = [
  1.0, 10.0, 100.0, 1000.0, 10000.0, 100000.0,
  1000000.0, 10000000.0, 100000000.0, 1000000000.0, 10000000000.0, 100000000000.0,
  1000000000000.0, 10000000000000.0, 100000000000000.0, 1000000000000000.0, 10000000000000000.0, 100000000000000000.0,
  1000000000000000000.0, 10000000000000000000.0, 100000000000000000000.0, 1e21, 1e22, 1e23,
  1e24, 1e25, 9.999999999999999e25, 1e27, 1e28, 1.0000000000000001e29,
  1e30, 1e31, 1e32, 1e33, 1.0000000000000001e34, 1e35,
  9.999999999999999e35, 1e37, 1e38, 1.0000000000000001e39, 1e40, 1e41,
  9.999999999999999e41, 1e43, 1e44, 1e45, 1e46, 1e47,
  1e48, 1.0000000000000001e49, 1e50, 1e51, 1e52, 1e53,
  1e54, 1e55, 1e56, 1e57, 1.0000000000000001e58, 1e59,
  1e60, 1.0000000000000001e61, 1e62, 1e63, 1e64, 1e65,
  1e66, 1e67, 1e68, 1e69, 9.999999999999999e69, 1e71,
  1e72, 1e73, 1e74, 1e75, 1e76, 1e77,
  1e78, 1e79, 1e80, 1e81, 1e82, 1e83,
  1e84, 1e85, 1e86, 1e87, 1e88, 1e89,
  1e90, 1e91, 1e92, 1e93, 1e94, 9.999999999999999e94,
  9.999999999999999e95, 1e97, 1e98, 1e99, 1e100, 1e101,
  1e102, 1e103, 1e104, 1e105, 1e106, 1e107,
  1e108, 1e109, 1e110, 1.0000000000000001e111, 1e112, 1e113,
  1e114, 1e115, 1e116, 1e117, 1e118, 1e119,
  1e120, 1e121, 1e122, 1e123, 1e124, 1e125,
  1.0000000000000001e126, 1e127, 1e128, 1e129, 1e130, 1e131,
  1e132, 1e133, 1e134, 1e135, 9.999999999999999e135, 1e137,
  1e138, 1e139, 1e140, 1e141, 9.999999999999999e141, 1e143,
  1e144, 1e145, 1e146, 1e147, 1e148, 1e149,
  1e150, 1e151, 1e152, 1e153, 1e154, 1e155,
  1e156, 1e157, 1e158, 1e159, 1e160, 1e161,
  1e162, 1e163, 1e164, 1.0000000000000001e165, 1.0000000000000001e166, 1e167,
  1e168, 1.0000000000000001e169, 1e170, 1e171, 1e172, 1e173,
  1e174, 1e175, 1e176, 1e177, 1e178, 1e179,
  1e180, 1e181, 1e182, 1e183, 1e184, 1e185,
  1e186, 1.0000000000000001e187, 1e188, 1e189, 1e190, 9.999999999999999e190,
  1e192, 1e193, 1e194, 1e195, 1e196, 1e197,
  1e198, 1e199, 1e200, 1e201, 1e202, 1e203,
  1e204, 1e205, 1e206, 1e207, 1e208, 1e209,
  1.0000000000000001e210, 1e211, 1e212, 1e213, 1e214, 1.0000000000000001e215,
  1e216, 1e217, 9.999999999999999e217, 1e219, 1e220, 1e221,
  1e222, 1e223, 1e224, 1.0000000000000001e225, 1e226, 1e227,
  1e228, 1e229, 1e230, 1e231, 9.999999999999999e231, 1e233,
  1e234, 1e235, 1e236, 1e237, 1e238, 1e239,
  1e240, 1e241, 9.999999999999999e241, 1e243, 9.999999999999999e243, 1e245,
  1e246, 1e247, 1e248, 1e249, 1e250, 1e251,
  1e252, 1e253, 1e254, 1e255, 1e256, 1e257,
  1e258, 1e259, 9.999999999999999e259, 1e261, 1e262, 1e263,
  1e264, 1e265, 1e266, 1e267, 1e268, 1e269,
  1e270, 1e271, 1e272, 1.0000000000000001e273, 1.0000000000000001e274, 1.0000000000000001e275,
  1e276, 1e277, 1e278, 9.999999999999999e278, 1e280, 1e281,
  1e282, 1e283, 9.999999999999999e283, 1e285, 1e286, 1e287,
  1e288, 1e289, 9.999999999999999e289, 1e291, 1e292, 1e293,
  9.999999999999999e293, 1e295, 1e296, 1e297, 1e298, 1e299,
  1e300, 1e301, 1e302, 1e303, 1e304, 1e305,
  1e306, 1e307, 1e308,
];

// ---------------------------------------------------------------------------
// ToNumber(string)
// ---------------------------------------------------------------------------

bool _isJsSpace(int c) =>
    c == 0x09 ||
    c == 0x0A ||
    c == 0x0B ||
    c == 0x0C ||
    c == 0x0D ||
    c == 0x20 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

final RegExp _decLit = RegExp(r'^[+-]?(?:Infinity|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)$');
final RegExp _hexLit = RegExp(r'^0[xX][0-9a-fA-F]+$');
final RegExp _octLit = RegExp(r'^0[oO][0-7]+$');
final RegExp _binLit = RegExp(r'^0[bB][01]+$');

/// JavaScript's `Number(s)` (StringToNumber).
double jsStringToNumber(String s) {
  var a = 0, b = s.length;
  while (a < b && _isJsSpace(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && _isJsSpace(s.codeUnitAt(b - 1))) {
    b--;
  }
  if (a == b) return 0;
  final t = (a == 0 && b == s.length) ? s : s.substring(a, b);
  if (_decLit.hasMatch(t)) {
    if (t.endsWith('Infinity')) {
      return t.startsWith('-') ? double.negativeInfinity : double.infinity;
    }
    // Normaliza "1." e ".5" para o double.parse do Dart.
    var u = t;
    final eIdx = u.indexOf(RegExp('[eE]'));
    var mant = eIdx < 0 ? u : u.substring(0, eIdx);
    final exp = eIdx < 0 ? '' : u.substring(eIdx);
    if (mant.endsWith('.')) mant = '${mant}0';
    if (mant.startsWith('.')) {
      mant = '0$mant';
    } else if (mant.startsWith('+.') || mant.startsWith('-.')) {
      mant = '${mant[0]}0${mant.substring(1)}';
    }
    u = mant + exp;
    return double.parse(u);
  }
  if (_hexLit.hasMatch(t)) return BigInt.parse(t.substring(2), radix: 16).toDouble();
  if (_octLit.hasMatch(t)) return BigInt.parse(t.substring(2), radix: 8).toDouble();
  if (_binLit.hasMatch(t)) return BigInt.parse(t.substring(2), radix: 2).toDouble();
  return double.nan;
}

/// JS's `String.prototype.substr(start, length)` (a negative start counts
/// from the end).
String jsSubstr(String s, int start, [int? length]) {
  final n = s.length;
  if (start < 0) {
    start = n + start;
    if (start < 0) start = 0;
  }
  if (start > n) start = n;
  var end = length == null ? n : start + (length < 0 ? 0 : length);
  if (end > n) end = n;
  if (end <= start) return '';
  return s.substring(start, end);
}
