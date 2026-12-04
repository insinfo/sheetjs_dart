// Teste de conformidade do SSF com o SheetJS real.
//
// Os casos esperados estão em test/fixtures/ssf/cases.json, gerados por
// `TZ=UTC node tool/ssf_gen_fixtures.js <pasta-do-sheetjs>` a partir do
// SheetJS 0.20.3. Cada divergência é listada (até um limite) no relatório.
//
// Uso: dart run test/ssf_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:sheetjs_dart/src/ssf/dates.dart';
import 'package:sheetjs_dart/src/ssf/ssf.dart';
import 'harness.dart';

late final Map<String, Object?> _fx;

Object? _decVal(Object? j) {
  if (j == null) return null;
  final m = j as Map<String, Object?>;
  if (m.containsKey('n')) return double.parse(m['n'] as String);
  if (m.containsKey('s')) return m['s'] as String;
  if (m.containsKey('b')) return m['b'] as bool;
  if (m.containsKey('d')) {
    return DateTime.fromMillisecondsSinceEpoch(m['d'] as int, isUtc: true);
  }
  throw StateError('valor desconhecido: $j');
}

String _show(Object? v) {
  if (v is String) return jsonEncode(v);
  if (v is DateTime) return 'Date(${v.toIso8601String()})';
  if (v is double && v == 0 && v.isNegative) return '-0';
  return '$v';
}

/// Acumula divergências de uma categoria.
class _Report {
  final String name;
  int total = 0, ok = 0;
  final List<String> diffs = [];
  _Report(this.name);

  void check(String label, Object? expected, Object? Function() actual) {
    total++;
    final exp = expected as Map<String, Object?>;
    Object? got;
    Object? err;
    try {
      got = actual();
    } catch (e) {
      err = e;
    }
    bool pass;
    if (exp.containsKey('e')) {
      pass = err != null;
    } else {
      pass = err == null && got == exp['r'];
    }
    if (pass) {
      ok++;
    } else if (diffs.length < 40) {
      diffs.add('$label\n      esperado: ${exp.containsKey('e') ? 'EXCEÇÃO (${exp['e']})' : _show(exp['r'])}'
          '\n      obtido:   ${err != null ? 'EXCEÇÃO ($err)' : _show(got)}');
    }
  }

  void eq(String label, Object? expected, Object? got) {
    total++;
    if (expected == got) {
      ok++;
    } else if (diffs.length < 40) {
      diffs.add('$label\n      esperado: ${_show(expected)}\n      obtido:   ${_show(got)}');
    }
  }

  void finish() {
    final rate = total == 0 ? 100 : ok * 100 / total;
    stdout.writeln('  $name: $ok/$total (${rate.toStringAsFixed(3)}%)');
    _grandTotal += total;
    _grandOk += ok;
    if (ok != total) {
      throw TestFailure('${total - ok} divergência(s) em $name:\n    ${diffs.join('\n    ')}');
    }
  }
}

int _grandTotal = 0, _grandOk = 0;

Future<void> main() async {
  final file = File.fromUri(Platform.script.resolve('fixtures/ssf/cases.json'));
  _fx = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final values = (_fx['values'] as List).map(_decVal).toList();

  group('SSF.format vs SheetJS', () {
    test('formatos fixos e fuzz × valores', () {
      final rep = _Report('format');
      for (final c in (_fx['format'] as List).cast<Map<String, Object?>>()) {
        final f = c['f'];
        final Object fmt = f is Map ? (f['i'] as int) : f as String;
        final o = c['o'] as Map<String, Object?>?;
        final d1904 = o?['date1904'] == true;
        final dateNF = o?['dateNF'] as String?;
        final tbl = (o?['table'] as Map<String, Object?>?)
            ?.map((k, v) => MapEntry(int.parse(k), v as String));
        final idxs = (c['v'] as List?)?.cast<int>() ??
            List<int>.generate(values.length, (i) => i);
        final res = c['r'] as List;
        for (var k = 0; k < idxs.length; ++k) {
          final v = values[idxs[k]];
          final label = 'format(${_show(fmt)}, ${_show(v)}${o == null ? '' : ', $o'})';
          rep.check(label, res[k],
              () => SSF.format(fmt, v, date1904: d1904, table: tbl, dateNF: dateNF));
          // O mesmo valor inteiro passado como int do Dart deve dar o mesmo.
          if (v is double && v.isFinite && v == v.truncateToDouble() && v.abs() < 9e15 && !(v == 0 && v.isNegative)) {
            rep.check('$label [int]', res[k],
                () => SSF.format(fmt, v.toInt(), date1904: d1904, table: tbl, dateNF: dateNF));
          }
        }
      }
      rep.finish();
    });

    test('números aleatórios em formatos comuns', () {
      final rep = _Report('rand');
      final r = _fx['rand'] as Map<String, Object?>;
      final fmts = (r['formats'] as List).cast<String>();
      for (final c in (r['cases'] as List).cast<List<Object?>>()) {
        final v = double.parse(c[0] as String);
        final res = c[1] as List;
        for (var k = 0; k < fmts.length; ++k) {
          rep.check('format(${_show(fmts[k])}, ${c[0]})', res[k], () => SSF.format(fmts[k], v));
        }
      }
      rep.finish();
    });

    test('datas aleatórias (1900 e 1904)', () {
      final rep = _Report('drand');
      final r = _fx['drand'] as Map<String, Object?>;
      final fmts = (r['formats'] as List).cast<String>();
      for (final c in (r['cases'] as List).cast<List<Object?>>()) {
        final v = double.parse(c[0] as String);
        final res = c[1] as List, res4 = c[2] as List;
        for (var k = 0; k < fmts.length; ++k) {
          rep.check('format(${_show(fmts[k])}, ${c[0]})', res[k], () => SSF.format(fmts[k], v));
          rep.check('format(${_show(fmts[k])}, ${c[0]}, 1904)', res4[k],
              () => SSF.format(fmts[k], v, date1904: true));
        }
      }
      rep.finish();
    });

    test('General', () {
      final rep = _Report('general');
      for (final c in (_fx['general'] as List).cast<List<Object?>>()) {
        final v = double.parse(c[0] as String);
        rep.check('general(${c[0]})', c[1], () => SSF.general(v));
      }
      rep.finish();
    });
  });

  group('outras funções vs SheetJS', () {
    test('isDate', () {
      final rep = _Report('isDate');
      for (final c in (_fx['isDate'] as List).cast<List<Object?>>()) {
        rep.check('isDate(${_show(c[0])})', c[1], () => SSF.isDate(c[0] as String));
      }
      rep.finish();
    });

    test('parseDateCode', () {
      final rep = _Report('parseDateCode');
      for (final c in (_fx['parseDateCode'] as List).cast<List<Object?>>()) {
        final v = double.parse(c[0] as String);
        final dc = SSF.parseDateCode(v, date1904: c[1] as bool, b2: c[2] as bool);
        final exp = c[3] as List?;
        final got = dc == null
            ? null
            : [dc.D, dc.T, _jsNum(dc.u), dc.y, dc.m, dc.d, dc.H, dc.M, dc.S, dc.q];
        rep.eq('parseDateCode(${c[0]}, 1904=${c[1]}, b2=${c[2]})',
            exp == null ? null : jsonEncode(exp), got == null ? null : jsonEncode(got));
      }
      rep.finish();
    });

    test('datenum', () {
      final rep = _Report('datenum');
      for (final c in (_fx['datenum'] as List).cast<List<Object?>>()) {
        final d = DateTime.fromMillisecondsSinceEpoch(c[0] as int, isUtc: true);
        rep.eq('datenum(${d.toIso8601String()}, 1904=${c[1]})', double.parse(c[2] as String),
            datenum(d, date1904: c[1] as bool));
      }
      rep.finish();
    });

    test('numdate', () {
      final rep = _Report('numdate');
      for (final c in (_fx['numdate'] as List).cast<List<Object?>>()) {
        final v = double.parse(c[0] as String);
        final exp = c[1];
        if (exp is Map) {
          // O SheetJS devolve o próprio número para 60 <= v < 61 (29/02/1900
          // fictício); aqui devolvemos 01/03/1900 + fração (documentado).
          final got = numdate(v);
          rep.eq('numdate($v) [29/02/1900]', true,
              got.year == 1900 && got.month == 3 && got.day == 1);
          continue;
        }
        rep.eq('numdate($v)', exp, numdate(v).millisecondsSinceEpoch);
      }
      rep.finish();
    });

    test('parseIsoDate', () {
      final rep = _Report('parseIsoDate');
      for (final c in (_fx['parseDate'] as List).cast<List<Object?>>()) {
        final s = c[0] as String;
        rep.eq('parseIsoDate(${_show(s)})', c[1], parseIsoDate(s)?.millisecondsSinceEpoch);
        rep.eq('parseIsoDate(${_show(s)}, 1904)', c[2],
            parseIsoDate(s, date1904: true)?.millisecondsSinceEpoch);
      }
      rep.finish();
    });

    test('parseIsoDuration', () {
      final rep = _Report('parseIsoDuration');
      for (final c in (_fx['isodur'] as List).cast<List<Object?>>()) {
        final exp = c[1] == null ? null : double.parse((c[1] as Map)['n'] as String);
        final got = parseIsoDuration(c[0] as String);
        rep.eq('parseIsoDuration(${_show(c[0])})', exp == null ? 'null' : _jsNum(exp),
            got == null ? 'null' : _jsNum(got));
      }
      rep.finish();
    });

    test('load / loadTable / getTable / resetTable', () {
      SSF.resetTable();
      final rep = _Report('load');
      for (final c in (_fx['load'] as List).cast<List<Object?>>()) {
        switch (c[0]) {
          case 'load':
            rep.eq('load(${c[1]}, ${c[2]})', c[3], SSF.load(c[1] as String, c[2] as int?));
          case 'format':
            rep.eq('format(${c[1]}, ${c[2]})', c[3], SSF.format(c[1] as int, c[2] as num));
          case 'table':
            final exp = (c[1] as Map<String, Object?>)
                .map((k, v) => MapEntry(int.parse(k), v as String));
            rep.eq('getTable()', jsonEncode(_sorted(exp)), jsonEncode(_sorted(SSF.getTable())));
        }
      }
      SSF.resetTable();
      rep.finish();
    });
  });

  group('API', () {
    test('tabela padrão e reset', () {
      SSF.resetTable();
      final t = SSF.getTable();
      expect(t[0], 'General');
      expect(t[14], 'm/d/yy');
      expect(t[49], '@');
      t[0] = 'alterado'; // é uma cópia
      expect(SSF.getTable()[0], 'General');
      // Primeiro índice livre é o 5 (5..8 são formatos implícitos).
      expect(SSF.load('0.0000'), 5);
      expect(SSF.format(5, 1.5), '1.5000');
      expect(SSF.load('0.0000'), 5); // reaproveita o idêntico
      SSF.loadTable({60: '0.0', 61: 'dd/mm'});
      expect(SSF.getTable()[61], 'dd/mm');
      SSF.resetTable();
      expect(SSF.getTable().containsKey(5), false);
      expect(SSF.loadFixed('d.m'), 5);
      expect(SSF.getTable()[5], 'd\\.m');
      expect(SSF.format(5, 45000), '15.3');
      SSF.resetTable();
    });

    test('exemplos pt-BR', () {
      expect(SSF.format('#,##0.00', 1234567.891), '1,234,567.89');
      expect(SSF.format('"R\$ "#,##0.00', -1234.5), '-R\$ 1,234.50');
      expect(SSF.format('dd/mm/yyyy', DateTime.utc(2024, 1, 15)), '15/01/2024');
      expect(SSF.format('dd/mm/yyyy hh:mm:ss', 45306.5), '15/01/2024 12:00:00');
      expect(SSF.format('[hh]:mm:ss', 1.25), '30:00:00');
      expect(SSF.format(14, 60), '2/29/00');
      expect(SSF.format('0.00%', 0.1234), '12.34%');
      expect(SSF.format('# ?/?', 1.5), '1 1/2');
      expect(SSF.format('@', 'texto'), 'texto');
      expect(SSF.format('General', true), 'TRUE');
      expect(SSF.format('General', null), '');
      expectThrows(() => SSF.format('dd.mm.yyyy', 45000), 'SheetJS lança: bad second format');
      expectThrows(() => SSF.format('0;0;0;0;0', 1));
      expectThrows(() => SSF.format('0', <int>[]));
    });

    test('SSFDateCode', () {
      final dc = SSF.parseDateCode(45306.75)!;
      expect([dc.y, dc.m, dc.d, dc.H, dc.M, dc.S, dc.q], [2024, 1, 15, 18, 0, 0, 1]);
      expect(dc.D, 45306);
      expect(dc.T, 64800);
      expect(dc.u, 0.0);
      expect(SSF.parseDateCode(-1), null);
      expect(SSF.parseDateCode(60)!.toMap()['d'], 29);
      expect(SSF.parseDateCode(double.nan), null);
    });

    test('datas', () {
      expect(datenum(DateTime.utc(1900, 3, 1)), 61.0);
      // Fiel ao SheetJS (limite res < 60): 28/02/1900 vira 60, não 59.
      expect(datenum(DateTime.utc(1900, 2, 28)), 60.0);
      expect(datenum(DateTime.utc(1900, 2, 27)), 58.0);
      expect(numdate(60.5), DateTime.utc(1900, 3, 1, 12));
      expect(datenum(DateTime.utc(2024, 1, 15, 12)), 45306.5);
      expect(datenum(DateTime.utc(1904, 1, 1), date1904: true), 0.0);
      expect(numdate(45306.5), DateTime.utc(2024, 1, 15, 12));
      expect(numdate(0, date1904: true), DateTime.utc(1904, 1, 1));
      expect(parseIsoDate('2024-01-15T10:30:00Z'), DateTime.utc(2024, 1, 15, 10, 30));
      expect(parseIsoDate('2024-01-15T10:30:00-03:00'), DateTime.utc(2024, 1, 15, 13, 30));
      expect(parseIsoDate('lixo'), null);
      expect(parseIsoDuration('PT12H30M00S'), 45000.0);
      expect(parseIsoDuration('P1D'), null);
    });
  });

  await runTests();
  stdout.writeln('Conformidade total: $_grandOk/$_grandTotal casos '
      '(${(_grandTotal == 0 ? 100 : _grandOk * 100 / _grandTotal).toStringAsFixed(3)}%)');
}

/// Número no formato do `String(n)` do JS (para comparar u e durações).
String _jsNum(double v) {
  if (v == 0) return '0';
  if (v == v.truncateToDouble() && v.abs() < 1e21) return v.toInt().toString();
  return v.toString();
}

Map<String, String> _sorted(Map<int, String> m) {
  final ks = m.keys.toList()..sort();
  return {for (final k in ks) '$k': m[k]!};
}
