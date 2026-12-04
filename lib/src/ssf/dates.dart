/// Date conversions used in SheetJS (`bits/20_jsutils.js`).
///
/// Convention of this port: a [DateTime] represents UTC "wall-clock" time
/// (always create it with `DateTime.utc`). In SheetJS, `datenum` uses JS
/// *local* time; here there is no time zone: the result is the same SheetJS
/// would give when running with `TZ=UTC`. If a local [DateTime] is passed, its
/// fields (year, month, day, hour...) are read as if they were UTC.
library;

/// `Date.UTC(1899, 11, 30)`: epoch of Excel serial numbers.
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

/// Excel serial number for [d] (like SheetJS's `datenum`).
///
/// In the 1900 system it reproduces the Excel bug (the nonexistent 1900-02-29
/// occupies number 60, so earlier dates are offset by -1). Faithful to SheetJS,
/// the bound used is `res < 60`, so 1900-02-28 becomes 60 (not 59 as in
/// Excel); from 1900-03-01 onward it matches Excel. In the 1904 system it
/// subtracts 1462 days (`datenum1904 = datenum1900 - 1462`).
double datenum(DateTime d, {bool date1904 = false}) {
  final epoch = _wallMs(d);
  final res = (epoch - _dnthresh) / _msPerDay;
  if (date1904) {
    final r = res - 1462;
    return r < -1402 ? r - 1 : r;
  }
  return res < 60 ? res - 1 : res;
}

/// Inverse of [datenum] (like SheetJS's `numdate`), returning UTC.
///
/// Unavoidable difference: for `60 <= v < 61` (Excel's fictitious 1900-02-29)
/// SheetJS returns the number itself, since `Date` cannot represent that
/// date. Here we return 1900-03-01 plus the day fraction (the same computation
/// used for `v < 60`). With [date1904], `numdate(v + 1462)` is used.
DateTime numdate(num v, {bool date1904 = false}) {
  var x = v.toDouble();
  if (date1904) x += 1462;
  // For 60 <= x < 61 JS returns the number itself; we use x + 1 (1900-03-01).
  final ms = (x > 60 && !(x < 61) ? x : (x + 1)) * 24 * 60 * 60 * 1000 + _dnthresh;
  // `Date#setTime` truncates toward zero (TimeClip).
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

/// `Date.UTC(y, mo, d, h, mi, s, ms)` with the JS rule that years 0..99
/// become 1900..1999. Returns `null` outside the range of `Date`.
DateTime? _dateUtc(double y, double mo, double d,
    [double h = 0, double mi = 0, double s = 0, double ms = 0]) {
  if (y >= 0 && y <= 99) y += 1900;
  // Compute it like JS does (MakeDay/MakeTime), in milliseconds.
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

/// Like SheetJS's `parseDate`: parses [s] as a UTC date.
///
/// * `HH:MM[:SS[.sss]]` → time on 1899-12-31 (or 1904-01-01 if [date1904]);
/// * `YYYY-MM-DD`;
/// * `YYYY-MM-DD(T| )HH:MM[:SS[.sss]]` (no time zone);
/// * other cases: the ISO format of JS `Date` (`YYYY`, `YYYY-MM`, with `Z` or
///   an `±HH:MM` offset; no time zone = local time, which here is UTC).
///
/// Returns `null` where JS would return `Invalid Date`. The "free-form"
/// formats that V8 also accepts (e.g. `"Jan 5 2020"`) are not supported.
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

/// Like SheetJS's `parse_isodur`: an ISO 8601 duration in seconds.
///
/// As in the original, only the time part (`T...H...M...S`) is accepted and
/// fractions are truncated (`parseInt`). Where SheetJS throws (text that is
/// not a duration, or `Y`, month `M` or `D` fields) it returns `null`.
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
        // D multiplies by 24*60 and falls through to the M case, which
        // requires `time`: in SheetJS this always throws (D comes before T).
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
    // parseInt("." + ...) is NaN in JS.
    sec += im == null ? double.nan : mt * int.parse(im[0]!.trim());
  }
  return sec;
}
