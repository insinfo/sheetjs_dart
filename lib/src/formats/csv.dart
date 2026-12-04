/// Reading of CSV/TSV/DSV, ported from `dsv_to_sheet_str` and `guess_sep`
/// (`bits/77_parsetab.js`) and from `fuzzynum`/`fuzzydate` (`bits/20_jsutils.js`).
library;

import '../model/address.dart';
import '../model/cell.dart';
import '../model/worksheet.dart';
import '../options.dart';
import '../ssf/dates.dart';
import '../ssf/ssf.dart';

const Map<int, String> _guessSeps = {0x2C: ',', 0x09: '\t', 0x3B: ';', 0x7C: '|'};
const Map<int, int> _sepWeights = {0x2C: 3, 0x09: 2, 0x3B: 1, 0x7C: 0};

/// The most frequent separator outside quotes in the first 1024 characters.
String guessSeparator(String str) {
  final cnt = <int, int>{};
  var instr = false;
  final n = str.length < 1024 ? str.length : 1024;
  for (var i = 0; i < n; ++i) {
    final cc = str.codeUnitAt(i);
    if (cc == 0x22) {
      instr = !instr;
    } else if (!instr && _guessSeps.containsKey(cc)) {
      cnt[cc] = (cnt[cc] ?? 0) + 1;
    }
  }
  final cands = cnt.isEmpty ? _sepWeights.entries.map((e) => (e.value, e.key)).toList() : cnt.entries.map((e) => (e.value, e.key)).toList();
  cands.sort((a, b) {
    final d = a.$1 - b.$1;
    return d != 0 ? d : _sepWeights[a.$2]! - _sepWeights[b.$2]!;
  });
  return _guessSeps[cands.last.$2] ?? ',';
}

bool _isJsSpace(int c) =>
    c == 32 || (c >= 9 && c <= 13) || c == 0xA0 || c == 0xFEFF || c == 0x2028 || c == 0x2029 || c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) || c == 0x202F || c == 0x205F || c == 0x3000;

String _jsTrim(String s) {
  var a = 0, b = s.length;
  while (a < b && _isJsSpace(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && _isJsSpace(s.codeUnitAt(b - 1))) {
    b--;
  }
  return a == 0 && b == s.length ? s : s.substring(a, b);
}

final RegExp _decimal = RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$');

/// JavaScript `Number(s)`.
double jsNumber(String s) {
  final t = _jsTrim(s);
  if (t.isEmpty) return 0;
  if (_decimal.hasMatch(t)) return double.parse(t);
  switch (t) {
    case 'Infinity':
    case '+Infinity':
      return double.infinity;
    case '-Infinity':
      return double.negativeInfinity;
  }
  if (t.length > 2 && t.codeUnitAt(0) == 48) {
    final p = t.codeUnitAt(1) | 0x20;
    final radix = p == 0x78 ? 16 : (p == 0x62 ? 2 : (p == 0x6F ? 8 : 0));
    if (radix != 0) {
      final v = int.tryParse(t.substring(2), radix: radix);
      if (v != null) return v.toDouble();
    }
  }
  return double.nan;
}

final RegExp _digit = RegExp(r'\d');
final RegExp _thousands = RegExp(r'(\d),(\d)');
final RegExp _paren = RegExp(r'[(]([^()]*)[)]');

/// `fuzzynum`: number with thousands separator, `$`, `%` or parentheses.
/// Returns `NaN` if it is not a number.
double fuzzyNum(String s) {
  var v = jsNumber(s);
  if (!v.isNaN) return v.isFinite ? v : double.nan;
  if (!_digit.hasMatch(s)) return v;
  var wt = 1.0;
  var ss = s.replaceAllMapped(_thousands, (m) => '${m[1]}${m[2]}').replaceAll(r'$', '');
  ss = ss.replaceAllMapped(RegExp('%'), (m) {
    wt *= 100;
    return '';
  });
  v = jsNumber(ss);
  if (!v.isNaN) return v / wt;
  ss = ss.replaceFirstMapped(_paren, (m) {
    wt = -wt;
    return m[1]!;
  });
  v = jsNumber(ss);
  if (!v.isNaN) return v / wt;
  return v;
}

final RegExp _fdre1 = RegExp(r'^(0?\d|1[0-2])(?:|:([0-5]?\d)(?:|(\.\d+)(?:|:([0-5]?\d))|:([0-5]?\d)(|\.\d+)))\s+([ap])m?$');
final RegExp _fdre2 = RegExp(r'^([01]?\d|2[0-3])(?:|:([0-5]?\d)(?:|(\.\d+)(?:|:([0-5]?\d))|:([0-5]?\d)(|\.\d+)))$');
final RegExp _fdiso = RegExp(r'^(\d+)-(\d+)-(\d+)[T ](\d+):(\d+)(:\d+)(\.\d+)?[Z]?$');
final RegExp _pdre3 = RegExp(r'^(\d+)-(\d+)-(\d+)[T ](\d+):(\d+)(:\d+)?(\.\d+)?');
final RegExp _ymd = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T]+(\d{1,2}):(\d{2})(?::(\d{2})(\.\d+)?)?)?$');
final RegExp _mdy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2})(\.\d+)?)?)?$');

DateTime _utc(int y, int mo, int d, [int h = 0, int mi = 0, int s = 0, int ms = 0]) =>
    DateTime.utc(y, mo, d, h, mi, s, ms);

int _ms(String? frac) => frac == null || frac.isEmpty ? 0 : (double.parse(frac) * 1000).round();

DateTime _fuzzyTime1(RegExpMatch m) {
  final pm = m[7] == 'p' ? 12 : 0;
  final h = int.parse(m[1]!) % 12 + pm;
  if (m[2] == null) return _utc(1899, 12, 31, h);
  if (m[3] != null) {
    if (m[4] != null) return _utc(1899, 12, 31, h, int.parse(m[2]!), int.parse(m[4]!), _ms(m[3]));
    return _utc(1899, 12, 31, pm, int.parse(m[1]!), int.parse(m[2]!), _ms(m[3]));
  }
  if (m[5] != null) return _utc(1899, 12, 31, h, int.parse(m[2]!), int.parse(m[5]!), _ms(m[6]));
  return _utc(1899, 12, 31, h, int.parse(m[2]!));
}

DateTime _fuzzyTime2(RegExpMatch m) {
  final h = int.parse(m[1]!);
  if (m[2] == null) return _utc(1899, 12, 31, h);
  if (m[3] != null) {
    if (m[4] != null) return _utc(1899, 12, 31, h, int.parse(m[2]!), int.parse(m[4]!), _ms(m[3]));
    return _utc(1899, 12, 31, 0, h, int.parse(m[2]!), _ms(m[3]));
  }
  if (m[5] != null) return _utc(1899, 12, 31, h, int.parse(m[2]!), int.parse(m[5]!), _ms(m[6]));
  return _utc(1899, 12, 31, h, int.parse(m[2]!));
}

bool _valid(int y, int mo, int d, int h, int mi, int s) =>
    mo >= 1 && mo <= 12 && d >= 1 && d <= 31 && h <= 24 && mi < 60 && s < 60 && DateTime.utc(y, mo, d).month == mo;

/// `fuzzydate`: date/time in text, or `null`. Accepts ISO, standalone times
/// (`13:45`, `1:45 pm`) and numeric dates `m/d/aaaa`, `aaaa-m-d` (like the
/// JS engine, which SheetJS relies on, and with the same rejection of text
/// containing letters).
DateTime? fuzzyDate(String s) {
  var m = _fdiso.firstMatch(s);
  if (m != null) return parseIsoDate(s);
  final lower = s.toLowerCase();
  final lnos = lower.replaceAll(RegExp(r'\s+'), ' ').trim();
  m = _fdre1.firstMatch(lnos);
  if (m != null) return _fuzzyTime1(m);
  m = _fdre2.firstMatch(lnos);
  if (m != null) return _fuzzyTime2(m);
  m = _pdre3.firstMatch(lnos);
  if (m != null) {
    final frac = m[7] == null ? 0 : int.parse('${m[7]!}0000'.substring(1, 4));
    return _utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!),
        m[6] == null ? 0 : int.parse(m[6]!.substring(1)), frac);
  }
  // o SheetJS recusa qualquer texto com caracteres além de dígitos e -:,/\ espaço
  if (RegExp(r'[^-0-9:,/\\ ]').hasMatch(s)) return null;
  final t = lnos;
  int y, mo, d;
  int h = 0, mi = 0, sec = 0, ms = 0;
  m = _ymd.firstMatch(t);
  if (m != null) {
    y = int.parse(m[1]!);
    mo = int.parse(m[2]!);
    d = int.parse(m[3]!);
  } else {
    m = _mdy.firstMatch(t);
    if (m == null) return null;
    mo = int.parse(m[1]!);
    d = int.parse(m[2]!);
    y = int.parse(m[3]!);
    if (m[3]!.length <= 2) y += y < 50 ? 2000 : 1900;
  }
  if (m[4] != null) {
    h = int.parse(m[4]!);
    mi = int.parse(m[5]!);
    sec = m[6] == null ? 0 : int.parse(m[6]!);
    ms = _ms(m[7]);
  }
  if (!_valid(y, mo, d, h, mi, sec)) return null;
  if (y - 1900 < 0 || y - 1900 > 8099) return null;
  return _utc(y, mo, d, h, mi, sec, ms);
}

final RegExp _dateNFtokens = RegExp(r'[dD]+|[mM]+|[yYeE]+|[Hh]+|[Ss]+');

/// `dateNF_regex`: RegExp that recognizes text in the [dateNF] format.
RegExp dateNFRegex(String dateNF) =>
    RegExp('^${dateNF.replaceAll(_dateNFtokens, '__D__').replaceAll(RegExp(r'[.*+?^${}()|[\]\\]'), r'\$&').replaceAll('__D__', r'(\d+)')}\$');

/// `dateNF_fix`: builds the ISO date from the groups of [match].
String dateNFFix(String dateNF, RegExpMatch match) {
  var y = -1, mo = -1, d = -1, h = -1, mi = -1, s = -1;
  final toks = _dateNFtokens.allMatches(dateNF).toList();
  for (var i = 0; i < toks.length && i + 1 <= match.groupCount; i++) {
    final v = int.tryParse(match[i + 1] ?? '') ?? -1;
    switch (toks[i].group(0)!.toLowerCase()[0]) {
      case 'y':
      case 'e':
        y = v;
      case 'd':
        d = v;
      case 'h':
        h = v;
      case 's':
        s = v;
      case 'm':
        if (h >= 0) {
          mi = v;
        } else {
          mo = v;
        }
    }
  }
  if (s >= 0 && mi == -1 && mo >= 0) {
    mi = mo;
    mo = -1;
  }
  String two(int v) => v.toString().padLeft(2, '0');
  var datestr = '${y >= 0 ? y : DateTime.now().year}';
  if (datestr.length > 4) datestr = datestr.substring(datestr.length - 4);
  if (datestr.length <= 2) datestr = '20${datestr.padLeft(2, '0')}';
  datestr = '${datestr.padLeft(4, '0')}-${two(mo >= 1 ? mo : 1)}-${two(d >= 1 ? d : 1)}';
  final timestr = '${two(h >= 0 ? h : 0)}:${two(mi >= 0 ? mi : 0)}:${two(s >= 0 ? s : 0)}';
  if (h == -1 && mi == -1 && s == -1) return datestr;
  if (y == -1 && mo == -1 && d == -1) return timestr;
  return '${datestr}T$timestr';
}

final RegExp _fuzzyFmla = RegExp(r'^=[A-Za-z_][\w.]*\(.*\)$|^=[$A-Za-z]+\$?\d+');

/// CSV/TSV → sheet (`dsv_to_sheet_str`).
WorkSheet csvToSheet(String str, ReadOptions o) {
  var sep = '';
  if (str.startsWith('sep=') && str.length > 5) {
    if (str.length > 6 && str.codeUnitAt(5) == 13 && str.codeUnitAt(6) == 10) {
      sep = str[4];
      str = str.substring(7);
    } else if (str.codeUnitAt(5) == 13 || str.codeUnitAt(5) == 10) {
      sep = str[4];
      str = str.substring(6);
    } else {
      sep = guessSeparator(str);
    }
  } else if (o.fs != null) {
    sep = o.fs!;
  } else {
    sep = guessSeparator(str);
  }
  final ws = WorkSheet();
  final range = CellRange.fromBounds(0, 0, 0, 0);
  var r = 0, c = 0;
  var start = 0, end = 0;
  final sepcc = sep.codeUnitAt(0);
  var instr = false;
  var cc = 0;
  var startcc = str.isEmpty ? 0 : str.codeUnitAt(0);
  final re = o.dateNF != null ? dateNFRegex(o.dateNF!) : null;
  final dateFmt = o.dateNF ?? SSF.getTable()[14] ?? 'm/d/yy';
  final data = ws.data;

  bool finishCell() {
    var s = str.substring(start, end);
    if (s.endsWith('\r')) s = s.substring(0, s.length - 1);
    if (s.length >= 2 && s.codeUnitAt(0) == 34 && s.codeUnitAt(s.length - 1) == 34) {
      s = s.substring(1, s.length - 1).replaceAll('""', '"');
    }
    Cell? cell;
    if (s.isEmpty) {
      cell = null;
    } else if (o.raw) {
      cell = Cell(CellType.s, s);
    } else if (s.trim().isEmpty) {
      cell = Cell(CellType.s, s);
    } else if (s.codeUnitAt(0) == 0x3D) {
      if (s.length > 2 && s.codeUnitAt(1) == 0x22 && s.codeUnitAt(s.length - 1) == 0x22) {
        cell = Cell(CellType.s, s.substring(2, s.length - 1).replaceAll('""', '"'));
      } else if (_fuzzyFmla.hasMatch(s)) {
        cell = Cell(CellType.s, s)..f = s.substring(1);
      } else {
        cell = Cell(CellType.s, s);
      }
    } else if (s == 'TRUE') {
      cell = Cell(CellType.b, true);
    } else if (s == 'FALSE') {
      cell = Cell(CellType.b, false);
    } else {
      final v = fuzzyNum(s);
      if (!v.isNaN) {
        cell = Cell(CellType.n, _clean(v));
      } else {
        final rm = re?.firstMatch(s);
        final d = rm != null ? parseIsoDate(dateNFFix(o.dateNF!, rm)) : fuzzyDate(s);
        if (d != null) {
          cell = o.cellDates ? Cell(CellType.d, d) : Cell(CellType.n, _clean(datenum(d)));
          if (o.cellNF) cell.z = dateFmt;
          if (o.cellText && o.dateNF != null) {
            cell.w = SSF.format(dateFmt, datenum(d));
          }
        } else if (s.codeUnitAt(0) == 0x23 && errorValues[s] != null) {
          cell = Cell(CellType.e, errorValues[s], s);
        } else {
          cell = Cell(CellType.s, s);
        }
      }
    }
    if (cell != null) {
      if (o.cellText) cell.w ??= s;
      while (data.length <= r) {
        data.add(null);
      }
      final row = data[r] ??= <Cell?>[];
      if (row.length <= c) row.length = c + 1;
      row[c] = cell;
    }
    start = end + 1;
    startcc = start < str.length ? str.codeUnitAt(start) : 0;
    if (range.e.c < c) range.e.c = c;
    if (range.e.r < r) range.e.r = r;
    if (cc == sepcc) {
      ++c;
    } else {
      c = 0;
      ++r;
      if (o.sheetRows > 0 && o.sheetRows <= r) return true;
    }
    return false;
  }

  outer:
  for (; end < str.length; ++end) {
    cc = str.codeUnitAt(end);
    if (cc == 0x22) {
      if (startcc == 0x22) instr = !instr;
    } else if (cc == 0x0d) {
      if (instr) continue;
      if (end + 1 < str.length && str.codeUnitAt(end + 1) == 0x0a) ++end;
      if (finishCell()) break outer;
    } else if (cc == sepcc || cc == 0x0a) {
      if (!instr && finishCell()) break outer;
    }
  }
  if (end - start > 0) finishCell();
  ws.ref = range;
  return ws;
}

num _clean(num v) {
  if (v is double && v == v.truncateToDouble() && v.abs() < 9007199254740992) return v.toInt();
  return v;
}
