/// Conversões de datas usadas no SheetJS (`bits/20_jsutils.js`).
///
/// Convenção deste port: um [DateTime] representa a hora "de parede" em UTC
/// (crie sempre com `DateTime.utc`). No SheetJS, `datenum` usa a hora *local*
/// do JS; aqui não existe fuso: o resultado é o mesmo que o SheetJS daria
/// rodando com `TZ=UTC`. Se um [DateTime] local for passado, seus campos
/// (ano, mês, dia, hora...) são lidos como se fossem UTC.
library;

/// `Date.UTC(1899, 11, 30)`: época dos números de série do Excel.
const int _dnthresh = -2209161600000;

/// `Date.UTC(1899, 11, 31)`.
const int _dnthresh1 = -2209075200000;

/// `Date.UTC(1904, 0, 1)`.
const int _dnthresh2 = -2082844800000;

const int _msPerDay = 86400000;

int _wallMs(DateTime d) => d.isUtc
    ? d.millisecondsSinceEpoch
    : DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second,
            d.millisecond)
        .millisecondsSinceEpoch;

/// Número de série do Excel para [d] (como `datenum` do SheetJS).
///
/// No sistema 1900 reproduz o bug do Excel (29/02/1900 inexistente ocupa o
/// número 60: datas anteriores recebem -1). Fiel ao SheetJS, o limite usado é
/// `res < 60`, então 28/02/1900 vira 60 (e não 59 como no Excel); de
/// 01/03/1900 em diante bate com o Excel. No sistema 1904 subtrai 1462 dias
/// (`datenum1904 = datenum1900 - 1462`).
double datenum(DateTime d, {bool date1904 = false}) {
  final epoch = _wallMs(d);
  final res = (epoch - _dnthresh) / _msPerDay;
  if (date1904) {
    final r = res - 1462;
    return r < -1402 ? r - 1 : r;
  }
  return res < 60 ? res - 1 : res;
}

/// Inverso de [datenum] (como `numdate` do SheetJS), devolvendo UTC.
///
/// Diferença inevitável: para `60 <= v < 61` (o 29/02/1900 fictício do
/// Excel) o SheetJS devolve o próprio número, pois `Date` não representa essa
/// data. Aqui devolvemos 01/03/1900 + a fração do dia (a mesma conta usada
/// para `v < 60`). Com [date1904] usa-se `numdate(v + 1462)`.
DateTime numdate(num v, {bool date1904 = false}) {
  var x = v.toDouble();
  if (date1904) x += 1462;
  // Para 60 <= x < 61 o JS devolve o número; usamos x + 1 (01/03/1900).
  final ms = (x > 60 && !(x < 61) ? x : (x + 1)) * 24 * 60 * 60 * 1000 + _dnthresh;
  // `Date#setTime` trunca em direção a zero (TimeClip).
  return DateTime.fromMillisecondsSinceEpoch(ms.truncate(), isUtc: true);
}

final RegExp _pdre1 = RegExp(r'^(\d+):(\d+)(:\d+)?(\.\d+)?$');
final RegExp _pdre2 = RegExp(r'^(\d+)-(\d+)-(\d+)$');
final RegExp _pdre3 =
    RegExp(r'^(\d+)-(\d+)-(\d+)[T ](\d+):(\d+)(:\d+)?(\.\d+)?$');
final RegExp _isoFull = RegExp(
    r'^([+-]\d{6}|\d{4})(?:-(\d{2})(?:-(\d{2}))?)?'
    r'(?:T(\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?)?'
    r'(Z|[+-]\d{2}:\d{2})?$');

/// `Date.UTC(y, mo, d, h, mi, s, ms)` com a regra do JS de que anos 0..99
/// viram 1900..1999. Devolve `null` fora da faixa de `Date`.
DateTime? _dateUtc(double y, double mo, double d,
    [double h = 0, double mi = 0, double s = 0, double ms = 0]) {
  if (y >= 0 && y <= 99) y += 1900;
  // Faz a conta como o JS (MakeDay/MakeTime) em milissegundos.
  final ym = y + (mo / 12).floorToDouble();
  final mn = mo - (mo / 12).floorToDouble() * 12;
  if (!ym.isFinite || ym.abs() > 275760) return null;
  final first = DateTime.utc(ym.toInt(), mn.toInt() + 1, 1);
  final t = first.millisecondsSinceEpoch +
      (d - 1) * _msPerDay +
      h * 3600000 +
      mi * 60000 +
      s * 1000 +
      ms;
  if (!t.isFinite || t.abs() > 8.64e15) return null;
  return DateTime.fromMillisecondsSinceEpoch(t.truncate(), isUtc: true);
}

/// Como `parseDate` do SheetJS: interpreta [s] como data UTC.
///
/// * `HH:MM[:SS[.sss]]` → hora sobre 31/12/1899 (ou 01/01/1904 se [date1904]);
/// * `YYYY-MM-DD`;
/// * `YYYY-MM-DD(T| )HH:MM[:SS[.sss]]` (sem fuso);
/// * demais casos: formato ISO do `Date` do JS (`YYYY`, `YYYY-MM`, com `Z` ou
///   deslocamento `±HH:MM`; sem fuso = hora local, que aqui é UTC).
///
/// Devolve `null` onde o JS devolveria `Invalid Date`. Os formatos "livres"
/// que o V8 também aceita (ex.: `"Jan 5 2020"`) não são suportados.
DateTime? parseIsoDate(String s, {bool date1904 = false}) {
  var m = _pdre1.firstMatch(s);
  if (m != null) {
    final ms = (date1904 ? _dnthresh2 : _dnthresh1) +
        ((int.parse(m[1]!) * 60 + int.parse(m[2]!)) * 60 +
                (m[3] != null ? int.parse(m[3]!.substring(1)) : 0)) *
            1000 +
        (m[4] != null ? int.parse('${m[4]!}000'.substring(1, 4)) : 0);
    if (ms.abs() > 8.64e15) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  m = _pdre2.firstMatch(s);
  if (m != null) {
    return _dateUtc(double.parse(m[1]!), double.parse(m[2]!) - 1,
        double.parse(m[3]!));
  }
  m = _pdre3.firstMatch(s);
  if (m != null) {
    return _dateUtc(
        double.parse(m[1]!),
        double.parse(m[2]!) - 1,
        double.parse(m[3]!),
        double.parse(m[4]!),
        double.parse(m[5]!),
        m[6] != null ? int.parse(m[6]!.substring(1)).toDouble() : 0,
        m[7] != null ? int.parse('${m[7]!}0000'.substring(1, 4)).toDouble() : 0);
  }
  m = _isoFull.firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m[1]!);
  if (m[1] == '-000000') return null;
  final mo = m[2] == null ? 1 : int.parse(m[2]!);
  final d = m[3] == null ? 1 : int.parse(m[3]!);
  final h = m[4] == null ? 0 : int.parse(m[4]!);
  final mi = m[5] == null ? 0 : int.parse(m[5]!);
  final sec = m[6] == null ? 0 : int.parse(m[6]!);
  final ms = m[7] == null ? 0 : int.parse('${m[7]!}00'.substring(0, 3));
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 24 || mi > 59 || sec > 59) {
    return null;
  }
  if (h == 24 && (mi != 0 || sec != 0 || ms != 0)) return null;
  if (y.abs() > 275760) return null;
  var t = DateTime.utc(y, mo, d, h, mi, sec, ms).millisecondsSinceEpoch;
  final tz = m[8];
  if (tz != null && tz != 'Z') {
    final off = int.parse(tz.substring(1, 3)) * 60 + int.parse(tz.substring(4, 6));
    t -= (tz[0] == '-' ? -off : off) * 60000;
  }
  if (t.abs() > 8.64e15) return null;
  return DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
}

final RegExp _isodur = RegExp(
    r'P([0-9\.]+Y)?([0-9\.]+M)?([0-9\.]+D)?T([0-9\.]+H)?([0-9\.]+M)?([0-9\.]+S)?');
final RegExp _leadInt = RegExp(r'^\s*[+-]?\d+');

/// Como `parse_isodur` do SheetJS: duração ISO 8601 em segundos.
///
/// Igual ao original, só a parte de tempo (`T...H...M...S`) é aceita e as
/// frações são truncadas (`parseInt`). Onde o SheetJS lança exceção (texto que
/// não é duração, ou campos `Y`, `M` de mês, `D`) devolve `null`.
double? parseIsoDuration(String s) {
  final m = _isodur.firstMatch(s);
  if (m == null) return null;
  var sec = 0.0;
  var time = false;
  for (var i = 1; i <= m.groupCount; ++i) {
    final g = m[i];
    if (g == null || g.isEmpty) continue;
    var mt = 1.0;
    if (i > 3) time = true;
    switch (g[g.length - 1]) {
      case 'Y':
        return null;
      case 'D':
        // D multiplica por 24*60 e cai no caso M, que exige `time`: no
        // SheetJS isso sempre lança exceção (D vem antes de T).
        if (!time) return null;
        mt *= 24 * 60 * 60;
      case 'H':
        mt *= 60 * 60;
      case 'M':
        if (!time) return null;
        mt *= 60;
      case 'S':
        break;
    }
    final im = _leadInt.firstMatch(g);
    // parseInt("." + ...) é NaN no JS.
    sec += im == null ? double.nan : mt * int.parse(im[0]!.trim());
  }
  return sec;
}
