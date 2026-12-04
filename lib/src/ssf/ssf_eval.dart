part of 'ssf.dart';

// ===========================================================================
// eval_fmt do SSF, dividido em "compilação" (feita uma vez por seção de
// formato e guardada em cache) e "renderização" (feita a cada valor).
//
// O eval_fmt original tem 4 fases:
//   1. tokenização (com retornos antecipados "" quando a data é inválida);
//   2. varredura de partes de data/hora e arredondamento do tempo;
//   3. substituição dos campos de data e junção dos tokens numéricos;
//   4. distribuição dos dígitos do número pelos tokens.
// A tokenização e a junção da fase 3 dependem só do texto do formato, de
// `flen === 1` e de a data (`dt`) existir ou não — então são pré-calculadas.
// ===========================================================================

// Tipos de token: o código do caractere usado como `t` no JS.
const int _tt = 116; // 't' literal
const int _tT = 84; // 'T' texto dinâmico
const int _tG = 71; // 'G' General
const int _tX = 88; // 'X' B1/B2
const int _tm = 109, _td = 100, _ty = 121, _th = 104, _tH = 72, _tM = 77;
const int _ts = 115, _te = 101, _tg = 103, _tb = 98, _tZ = 90;
const int _tn = 110; // 'n' número
const int _tQ = 63; // '?'
const int _tLP = 40, _tRP = 41; // '(' ')'
const int _tSp = 32; // ' '
const int _tDig = 68; // 'D' dígitos literais
const int _tSemi = 59; // ';' removido

// Tipos de valor dinâmico de um token.
const int _dynNone = 0;
const int _dynDate = 1; // escreve campo de data (SSF_write_date)
const int _dynGeneral = 2; // SSF_general(v)
const int _dynText = 3; // '@' → o próprio valor
const int _dynAmPm = 4; // AM/PM, A/P, 上午/下午 (depende de dt.H)

// Eventos que calculam `dt` durante a tokenização.
const int _evDate = 0; // letra de data: if(v<0) return ""; dt nulo → ""
const int _evB1 = 1; // B1: dt nulo → ""
const int _evB2 = 2; // B2 (calendário hijri): dt nulo → ""
const int _evAbs = 3; // [h] [m] [s]: dt nulo → ""
const int _evAmPm = 4; // AM/PM etc.: dt nulo → ""
const int _evALit = 5; // 'A'/'a' literal: calcula dt mas não retorna

/// Código de data (equivalente ao objeto de SSF_parse_date_code), mutável e
/// com H/M/S/T/u em double para reproduzir o JS inclusive com NaN.
class _DC {
  int D;
  double T;
  double u;
  int y = 0, m = 0, d = 0;
  double H = 0, M = 0, S = 0;
  int q = 0;
  _DC(this.D, this.T, this.u);
}

/// Preenche y/m/d de [out] a partir de dias desde 01/01/1970, no calendário
/// gregoriano proléptico (algoritmo "civil_from_days" de H. Hinnant).
void _civil(int z, _DC out) {
  z += 719468;
  final era = (z >= 0 ? z : z - 146096) ~/ 146097;
  final doe = z - era * 146097;
  final yoe = (doe - doe ~/ 1460 + doe ~/ 36524 - doe ~/ 146096) ~/ 365;
  final y = yoe + era * 400;
  final doy = doe - (365 * yoe + yoe ~/ 4 - yoe ~/ 100);
  final mp = (5 * doy + 2) ~/ 153;
  out.d = doy - (153 * mp + 2) ~/ 5 + 1;
  final m = mp < 10 ? mp + 3 : mp - 9;
  out.m = m;
  out.y = m <= 2 ? y + 1 : y;
}

/// `SSF_parse_date_code(v, opts, b2)`.
///
/// O JS usa `new Date(1900, 0, 1)` em hora local; o cálculo de calendário é o
/// mesmo em qualquer fuso, exceto `SSF_fix_hijri`, que compara o `Date` com 60
/// (ms): aqui assumimos o comportamento com `TZ=UTC`.
_DC? _parseDateCode(double v, bool date1904, bool b2) {
  if (v > 2958465 || v < 0) return null;
  v = jsNormalizeXl(v);
  var date = toInt32(v);
  var time = jsFloor(86400 * (v - date));
  final out = _DC(date, time, 86400 * (v - date) - time);
  if (out.u.abs() < 1e-6) out.u = 0;
  if (date1904) date += 1462;
  if (out.u > 0.9999) {
    out.u = 0;
    if (++time == 86400) {
      out.T = time = 0;
      ++date;
      ++out.D;
    }
  }
  if (date == 60) {
    out
      ..y = b2 ? 1317 : 1900
      ..m = b2 ? 10 : 2
      ..d = 29
      ..q = 3;
  } else if (date == 0) {
    out
      ..y = b2 ? 1317 : 1900
      ..m = b2 ? 8 : 1
      ..d = b2 ? 29 : 0
      ..q = 6;
  } else {
    if (date > 60) --date;
    // 1 = 01/01/1900, que está 25567 dias antes de 01/01/1970.
    final z = date - 1 - 25567;
    _civil(z, out);
    var dow = (z + 4) % 7; // 01/01/1970 foi quinta-feira (4)
    if (date < 60) dow = (dow + 6) % 7;
    if (b2) {
      // SSF_fix_hijri: ano -= 581; `date < 60` compara o Date (ms) com 60.
      out.y -= 581;
      dow = (z + 4) % 7;
      if (z * 86400000 < 60) dow = (dow + 6) % 7;
    }
    out.q = dow;
  }
  if (time.isFinite) {
    final t = time.toInt(); // 0 <= t <= 86400
    out
      ..S = (t % 60).toDouble()
      ..M = ((t ~/ 60) % 60).toDouble()
      ..H = (t ~/ 3600).toDouble();
  } else {
    // Entrada NaN: o JS propaga NaN para S, M e H.
    out
      ..S = double.nan
      ..M = double.nan
      ..H = double.nan;
  }
  return out;
}

/// Strings "0".."99" (sem e com zero à esquerda) e anos "0000".."9999"
/// (preenchidos sob demanda): evitam `int.toString` no caminho quente.
final List<String> _num2 = List<String>.generate(100, (i) => '$i');
final List<String> _pad2 = List<String>.generate(100, (i) => i < 10 ? '0$i' : '$i');
final List<String?> _pad4 = List<String?>.filled(10000, null);

/// `pad0(v, d)` com atalho para inteiros pequenos.
String _pad0d(double v, int d) {
  if (v >= 0 && v < 100 && d <= 2 && v == v.truncateToDouble()) {
    final i = v.toInt();
    return d == 2 ? _pad2[i] : _num2[i];
  }
  if (d == 4 && v >= 0 && v < 10000 && v == v.truncateToDouble()) {
    final i = v.toInt();
    return _pad4[i] ??= _pad0(v, 4);
  }
  return _pad0(v, d);
}

/// `SSF_write_date(type, fmt, val, ss0)`.
String _writeDate(int type, String fmt, _DC val, int ss0) {
  double out = 0;
  var outl = 0;
  var y = val.y;
  switch (type) {
    case _tb:
    case _ty:
      if (type == _tb) y = val.y + 543;
      if (fmt.length <= 2) {
        out = (y % 100).toDouble();
        if (y < 0) out = y.remainder(100).toDouble();
        outl = 2;
      } else {
        out = y.remainder(10000).toDouble();
        outl = 4;
      }
    case _tm:
      switch (fmt.length) {
        case 1:
        case 2:
          out = val.m.toDouble();
          outl = fmt.length;
        case 3:
          return _months[val.m - 1][1];
        case 5:
          return _months[val.m - 1][0];
        default:
          return _months[val.m - 1][2];
      }
    case _td:
      switch (fmt.length) {
        case 1:
        case 2:
          out = val.d.toDouble();
          outl = fmt.length;
        case 3:
          return _days[val.q][0];
        default:
          return _days[val.q][1];
      }
    case _th:
      if (fmt.length > 2) throw FormatException('bad hour format: $fmt');
      out = 1 + (val.H + 11).remainder(12);
      outl = fmt.length;
    case _tH:
      if (fmt.length > 2) throw FormatException('bad hour format: $fmt');
      out = val.H;
      outl = fmt.length;
    case _tM:
      if (fmt.length > 2) throw FormatException('bad minute format: $fmt');
      out = val.M;
      outl = fmt.length;
    case _ts:
      if (fmt != 's' && fmt != 'ss' && fmt != '.0' && fmt != '.00' && fmt != '.000') {
        throw FormatException('bad second format: $fmt');
      }
      if (val.u == 0 && (fmt == 's' || fmt == 'ss')) return _pad0d(val.S, fmt.length);
      final double tt = ss0 >= 2 ? (ss0 == 3 ? 1000 : 100) : (ss0 == 1 ? 10 : 1);
      var ss = jsRound(tt * (val.S + val.u));
      if (ss >= 60 * tt) ss = 0;
      if (fmt == 's') return ss == 0 ? '0' : jsNumToString(ss / tt);
      final o = _pad0(ss, 2 + ss0);
      if (fmt == 'ss') return jsSubstr(o, 0, 2);
      return '.${jsSubstr(o, 2, fmt.length - 1)}';
    case _tZ:
      switch (fmt) {
        case '[h]':
        case '[hh]':
          out = val.D * 24 + val.H;
        case '[m]':
        case '[mm]':
          out = (val.D * 24 + val.H) * 60 + val.M;
        case '[s]':
        case '[ss]':
          out = ((val.D * 24 + val.H) * 60 + val.M) * 60 +
              (ss0 == 0 ? jsRound(val.S + val.u) : val.S);
        default:
          throw FormatException('bad abstime format: $fmt');
      }
      outl = fmt.length == 3 ? 1 : 2;
    case _te:
      out = y.toDouble();
      outl = 1;
  }
  return outl > 0 ? _pad0d(out, outl) : '';
}

/// `SSF_isgeneral(s, i)`: "General" (sem diferenciar maiúsculas) em s[i..].
bool _isGeneral(String s, int i) {
  return s.length >= 7 + i &&
      (s.codeUnitAt(i) | 32) == 103 &&
      (s.codeUnitAt(i + 1) | 32) == 101 &&
      (s.codeUnitAt(i + 2) | 32) == 110 &&
      (s.codeUnitAt(i + 3) | 32) == 101 &&
      (s.codeUnitAt(i + 4) | 32) == 114 &&
      (s.codeUnitAt(i + 5) | 32) == 97 &&
      (s.codeUnitAt(i + 6) | 32) == 108;
}

final RegExp _abstime = RegExp('\\[[HhMmSs\u0E0A\u0E19\u0E17]*\\]');
final RegExp _dollarBlock = RegExp(r'\$([^-\[\]]*)');
final RegExp _ssDot = RegExp(r'\.0+$');

/// Minúscula ASCII de um code unit.
int _lc(int c) => (c >= 65 && c <= 90) ? c | 32 : c;

/// Maiúsculas ASCII de `fmt.substr(i, n)` comparadas a [target].
bool _substrUpperEq(String fmt, int i, int n, String target) {
  final s = jsSubstr(fmt, i, n);
  if (s.length != target.length) return false;
  for (var k = 0; k < s.length; ++k) {
    var c = s.codeUnitAt(k);
    if (c >= 97 && c <= 122) c -= 32;
    if (c != target.codeUnitAt(k)) return false;
  }
  return true;
}

/// Lê um bloco `[...]` como no JS; devolve (texto, novo índice).
(String, int) _readBracket(String fmt, int i) {
  final sb = StringBuffer('[');
  final len = fmt.length;
  // while(fmt.charAt(i++) !== ']' && i < fmt.length) o += fmt.charAt(i);
  while (true) {
    final c = i < len ? fmt.codeUnitAt(i) : -1;
    i++;
    if (c == 93) break;
    if (!(i < len)) break;
    sb.writeCharCode(fmt.codeUnitAt(i));
  }
  return (sb.toString(), i);
}

const String _numChars = '0#?.,E+-%';
const String _defaultChars = ",\$-+/():!^&'~{}<>=€acfijklopqrtuvwxzP";

/// `fmt_is_date(fmt)`.
bool _fmtIsDate(String fmt) {
  var i = 0;
  final len = fmt.length;
  // charAt fora da faixa devolve "" — e "abc".indexOf("") é 0 (verdadeiro).
  String ch(int k) => (k >= 0 && k < len) ? fmt[k] : '';
  while (i < len) {
    final c = fmt[i];
    switch (c) {
      case 'G':
        if (_isGeneral(fmt, i)) i += 6;
        i++;
      case '"':
        while (true) {
          ++i;
          if (i < len && fmt.codeUnitAt(i) == 34) break;
          if (!(i < len)) break;
        }
        ++i;
      case '\\':
      case '_':
        i += 2;
      case '@':
        ++i;
      case 'B':
      case 'b':
        final n = ch(i + 1);
        if (n == '1' || n == '2') return true;
        return true;
      case 'M':
      case 'D':
      case 'Y':
      case 'H':
      case 'S':
      case 'E':
      case 'm':
      case 'd':
      case 'y':
      case 'h':
      case 's':
      case 'e':
      case 'g':
        return true;
      case 'A':
      case 'a':
      case '上':
        if (_substrUpperEq(fmt, i, 3, 'A/P')) return true;
        if (_substrUpperEq(fmt, i, 5, 'AM/PM')) return true;
        if (_substrUpperEq(fmt, i, 5, '上午/下午')) return true;
        ++i;
      case '[':
        final (o, ni) = _readBracket(fmt, i);
        i = ni;
        if (_abstime.hasMatch(o)) return true;
      case '.':
      case '0':
      case '#':
        while (i < len) {
          final cc = ch(++i);
          if (cc.isEmpty || _numChars.contains(cc)) continue;
          if (cc == '\\' && ch(i + 1) == '-') {
            final c2 = ch(i + 2);
            if (c2.isEmpty || c2 == '0' || c2 == '#') continue;
          }
          break;
        }
      case '?':
        while (ch(++i) == c) {}
      case '*':
        ++i;
        if (ch(i) == ' ' || ch(i) == '*') ++i;
      case '(':
      case ')':
        ++i;
      case '1':
      case '2':
      case '3':
      case '4':
      case '5':
      case '6':
      case '7':
      case '8':
      case '9':
        while (i < len) {
          final cc = ch(++i);
          if (!(cc.isEmpty || '0123456789'.contains(cc))) break;
        }
      default:
        ++i;
    }
  }
  return false;
}

/// Resultado da compilação de uma seção (para uma hipótese sobre `dt`).
class _Tok {
  /// Tipos finais (após a fase 3).
  late final List<int> types;

  /// Valores estáticos (os dinâmicos ficam vazios).
  late final List<String> vals;

  /// Tipo de valor dinâmico por token (_dyn*).
  late final List<int> dyn;

  /// Para _dynDate: código do campo; para _dynAmPm: não usado.
  late final List<int> dcode;

  /// Para _dynAmPm: texto de AM e de PM.
  late final List<String> am, pm;

  /// Para _dynDate: o texto do campo (o `fmt` de SSF_write_date).
  late final List<String> dfmt;

  /// Índices dos tokens dinâmicos, em ordem.
  late final List<int> dynIdx;

  /// Eventos que calculam dt (só o primeiro importa em dtOk).
  final List<int> events = [];

  /// Variante "dt nulo": algum evento que devolve "".
  bool strict = false;

  /// Erro de tokenização (lançado depois dos retornos antecipados).
  Object? err;

  int bt = 0, ss0 = 0;
  String nstr = '';
  _NumFmt? nfmt;
  /// Se a seção é um único token numérico (n ou ?), o texto dele.
  String? single;
}

class _TB {
  int t;
  String v;
  int dyn = _dynNone;
  String am = '', pm = '';
  _TB(this.t, this.v);
}

/// Tokeniza [fmt] (fases 1–3 estáticas). [dtOk]: supõe que o primeiro
/// evento de data produz `dt` válido; caso contrário supõe `dt` nulo.
_Tok _tokenize(String fmt, bool flen1, bool dtOk) {
  final res = _Tok();
  final out = <_TB>[];
  final len = fmt.length;
  String ch(int k) => (k >= 0 && k < len) ? fmt[k] : '';
  var i = 0;
  var lst = _tt;
  var hr = _tH;
  var dtSet = false;
  bool? isDateFmt;

  /// Registra um evento que calcula dt. Devolve false se a tokenização deve
  /// parar (variante dt nulo com evento que retorna "").
  bool event(int k) {
    if (dtSet) return true;
    res.events.add(k);
    if (dtOk) {
      dtSet = true;
      return true;
    }
    if (k != _evALit) {
      res.strict = true;
      return false;
    }
    return true;
  }

  loop:
  while (i < len) {
    var c = fmt.codeUnitAt(i);
    switch (c) {
      case 71: // 'G'
        if (!_isGeneral(fmt, i)) {
          res.err = FormatException('unrecognized character G in $fmt');
          break loop;
        }
        out.add(_TB(_tG, 'General')..dyn = _dynGeneral);
        i += 7;
      case 34: // '"'
        final sb = StringBuffer();
        while (true) {
          ++i;
          if (i >= len) break;
          final cc = fmt.codeUnitAt(i);
          if (cc == 34) break;
          sb.writeCharCode(cc);
        }
        out.add(_TB(_tt, sb.toString()));
        ++i;
      case 92: // '\\'
        final w = ch(++i);
        final t = w == '(' ? _tLP : (w == ')' ? _tRP : _tt);
        out.add(_TB(t, w));
        ++i;
      case 95: // '_'
        out.add(_TB(_tt, ' '));
        i += 2;
      case 64: // '@'
        out.add(_TB(_tT, '')..dyn = _dynText);
        ++i;
      case 66: // 'B'
      case 98: // 'b'
        final n = ch(i + 1);
        if (n == '1' || n == '2') {
          if (!event(n == '2' ? _evB2 : _evB1)) break loop;
          out.add(_TB(_tX, jsSubstr(fmt, i, 2)));
          lst = c;
          i += 2;
          continue loop;
        }
        continue dateLetter;
      dateLetter:
      case 77: // M
      case 68: // D
      case 89: // Y
      case 72: // H
      case 83: // S
      case 69: // E
      case 109: // m
      case 100: // d
      case 121: // y
      case 104: // h
      case 115: // s
      case 101: // e
      case 103: // g
        c = _lc(c);
        if (!event(_evDate)) break loop;
        final sb = StringBuffer()..writeCharCode(c);
        while (++i < len && _lc(fmt.codeUnitAt(i)) == c) {
          sb.writeCharCode(c);
        }
        if (c == _tm && _lc(lst) == _th) c = _tM;
        if (c == _th) c = hr;
        out.add(_TB(c, sb.toString())..dyn = _dynDate);
        lst = c;
      case 65: // 'A'
      case 97: // 'a'
      case 0x4E0A: // '上'
        final q = _TB(c, String.fromCharCode(c));
        var matched = true;
        if (_substrUpperEq(fmt, i, 3, 'A/P')) {
          q
            ..am = String.fromCharCode(c)
            ..pm = ch(i + 2);
          hr = _th;
          i += 3;
        } else if (_substrUpperEq(fmt, i, 5, 'AM/PM')) {
          q
            ..am = 'AM'
            ..pm = 'PM';
          i += 5;
          hr = _th;
        } else if (_substrUpperEq(fmt, i, 5, '上午/下午')) {
          q
            ..am = '上午'
            ..pm = '下午';
          i += 5;
          hr = _th;
        } else {
          matched = false;
          q.t = _tt;
          ++i;
        }
        if (matched) {
          q
            ..t = _tT
            ..dyn = _dynAmPm
            ..v = '';
        }
        if (!event(matched ? _evAmPm : _evALit)) break loop;
        out.add(q);
        lst = c;
      case 91: // '['
        final (o, ni) = _readBracket(fmt, i);
        i = ni;
        if (!o.endsWith(']')) {
          res.err = FormatException('unterminated "[" block: |$o|');
          break loop;
        }
        if (_abstime.hasMatch(o)) {
          if (!event(_evAbs)) break loop;
          final lo = String.fromCharCodes(o.codeUnits.map(_lc));
          out.add(_TB(_tZ, lo)..dyn = _dynDate);
          lst = o.codeUnitAt(1);
        } else if (o.contains('\$')) {
          final mm = _dollarBlock.firstMatch(o);
          final g = mm?[1];
          final s = (g == null || g.isEmpty) ? '\$' : g;
          isDateFmt ??= _fmtIsDate(fmt);
          if (!isDateFmt) out.add(_TB(_tt, s));
        }
      case 46: // '.'
        if (dtSet) {
          final sb = StringBuffer('.');
          while (++i < len && fmt.codeUnitAt(i) == 48) {
            sb.writeCharCode(48);
          }
          out.add(_TB(_ts, sb.toString())..dyn = _dynDate);
          continue loop;
        }
        continue number;
      number:
      case 48: // '0'
      case 35: // '#'
        final sb = StringBuffer()..writeCharCode(c);
        while (++i < len && _numChars.contains(fmt[i])) {
          sb.writeCharCode(fmt.codeUnitAt(i));
        }
        out.add(_TB(_tn, sb.toString()));
      case 63: // '?'
        final sb = StringBuffer('?');
        while (++i < len && fmt.codeUnitAt(i) == 63) {
          sb.writeCharCode(63);
        }
        out.add(_TB(_tQ, sb.toString()));
        lst = c;
      case 42: // '*'
        ++i;
        final n = ch(i);
        if (n == ' ' || n == '*') ++i;
      case 40: // '('
      case 41: // ')'
        out.add(_TB(flen1 ? _tt : c, String.fromCharCode(c)));
        ++i;
      case 49:
      case 50:
      case 51:
      case 52:
      case 53:
      case 54:
      case 55:
      case 56:
      case 57: // '1'..'9'
        final sb = StringBuffer()..writeCharCode(c);
        while (++i < len) {
          final cc = fmt.codeUnitAt(i);
          if (cc < 48 || cc > 57) break;
          sb.writeCharCode(cc);
        }
        out.add(_TB(_tDig, sb.toString()));
      case 32: // ' '
        out.add(_TB(_tSp, ' '));
        ++i;
      case 36: // '$'
        out.add(_TB(_tt, '\$'));
        ++i;
      default:
        final cs = String.fromCharCode(c);
        if (!_defaultChars.contains(cs)) {
          res.err = FormatException('unrecognized character $cs in $fmt');
          break loop;
        }
        out.add(_TB(_tt, cs));
        ++i;
    }
  }

  if (res.err != null || res.strict) {
    res
      ..types = const []
      ..vals = const []
      ..dyn = const []
      ..dcode = const []
      ..am = const []
      ..pm = const []
      ..dfmt = const []
      ..dynIdx = const [];
    return res;
  }

  // ---- Fase 2: partes de data/hora (varredura de trás para frente) ----
  var bt = 0, ss0 = 0;
  lst = _tt;
  for (var k = out.length - 1; k >= 0; --k) {
    final tk = out[k];
    switch (tk.t) {
      case _th:
      case _tH:
        tk.t = hr;
        lst = _th;
        if (bt < 1) bt = 1;
      case _ts:
        final ssm = _ssDot.firstMatch(tk.v);
        if (ssm != null) {
          final l = ssm[0]!.length - 1;
          if (l > ss0) ss0 = l;
          bt = 4;
        }
        if (bt < 3) bt = 3;
        lst = tk.t;
      case _td:
      case _ty:
      case _te:
        lst = tk.t;
      case _tM:
        lst = tk.t;
        if (bt < 2) bt = 2;
      case _tm:
        if (lst == _ts) {
          tk.t = _tM;
          if (bt < 2) bt = 2;
        }
      case _tZ:
        if (bt < 1 && tk.v.contains(RegExp('[Hh]'))) bt = 1;
        if (bt < 2 && tk.v.contains(RegExp('[Mm]'))) bt = 2;
        if (bt < 3 && tk.v.contains(RegExp('[Ss]'))) bt = 3;
    }
  }
  res
    ..bt = bt
    ..ss0 = ss0;

  // ---- Fase 3 (parte estática): datas viram 't', números são juntados ----
  final nstr = StringBuffer();
  final dcode = List<int>.filled(out.length, 0);
  for (var k = 0; k < out.length; ++k) {
    final tk = out[k];
    switch (tk.t) {
      case _tt:
      case _tT:
      case _tSp:
      case _tDig:
        break;
      case _tX:
        tk
          ..v = ''
          ..t = _tSemi;
      case _td:
      case _tm:
      case _ty:
      case _th:
      case _tH:
      case _tM:
      case _ts:
      case _te:
      case _tb:
      case _tZ:
        dcode[k] = tk.t;
        tk.dyn = _dynDate;
        tk.t = _tt;
      case _tn:
      case _tQ:
        var jj = k + 1;
        while (jj < out.length) {
          final c = out[jj].t;
          final nx = jj + 1 < out.length ? out[jj + 1] : null;
          final ok = c == _tQ ||
              c == _tDig ||
              ((c == _tSp || c == _tt) &&
                  nx != null &&
                  (nx.t == _tQ || nx.t == _tt && nx.v == '/')) ||
              (c == _tt &&
                  (out[jj].v == '/' ||
                      out[jj].v == ' ' && nx != null && nx.t == _tQ));
          if (!ok) break;
          tk.v += out[jj].v;
          out[jj] = _TB(_tSemi, '');
          ++jj;
        }
        nstr.write(tk.v);
        k = jj - 1;
      case _tG:
        tk.t = _tt;
    }
  }
  // Tokens 'g' (era) não são tratados pelo SheetJS: ficam com o texto.
  for (final tk in out) {
    if (tk.t == _tg) tk.dyn = _dynNone;
  }

  res
    ..types = [for (final tk in out) tk.t]
    ..vals = [for (final tk in out) tk.dyn == _dynNone ? tk.v : '']
    ..dyn = [for (final tk in out) tk.dyn]
    ..dcode = dcode
    ..am = [for (final tk in out) tk.am]
    ..pm = [for (final tk in out) tk.pm]
    ..dynIdx = [
      for (var k = 0; k < out.length; ++k)
        if (out[k].dyn != _dynNone) k
    ]
    ..nstr = nstr.toString();
  res.dfmt = [for (final tk in out) tk.dyn == _dynDate ? tk.v : ''];
  if (res.nstr.isNotEmpty) res.nfmt = _numFmt(res.nstr);
  if (out.length == 1 && (out[0].t == _tn || out[0].t == _tQ)) res.single = out[0].v;
  return res;
}
