/// Executor de testes mínimo, para o pacote não depender de `package:test`.
///
/// Uso: `group('nome', () { test('caso', () { expect(a, b); }); });` e, no
/// `main` do arquivo, `await runTests();`. O processo sai com código 1 se algum
/// teste falhar.
library;

import 'dart:async';
import 'dart:io';

typedef _Body = FutureOr<void> Function();

final List<(String, _Body)> _tests = [];
final List<String> _prefix = [];

void group(String name, void Function() body) {
  _prefix.add(name);
  try {
    body();
  } finally {
    _prefix.removeLast();
  }
}

void test(String name, _Body body) {
  _tests.add(([..._prefix, name].join(' > '), body));
}

class TestFailure implements Exception {
  final String message;
  TestFailure(this.message);
  @override
  String toString() => message;
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is num && b is num) {
    if (a.isNaN && b.isNaN) return true;
    return a == b;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_deepEquals(a[k], b[k])) return false;
    }
    return true;
  }
  return a == b;
}

void expect(Object? actual, Object? expected, {String? reason}) {
  if (!_deepEquals(actual, expected)) {
    throw TestFailure('Esperado: ${_show(expected)}\n'
        '  Obtido:   ${_show(actual)}'
        '${reason == null ? '' : '\n  Motivo:   $reason'}');
  }
}

void expectTrue(bool cond, [String? reason]) {
  if (!cond) throw TestFailure('Condição falsa${reason == null ? '' : ': $reason'}');
}

void expectThrows(void Function() body, [String? reason]) {
  try {
    body();
  } catch (_) {
    return;
  }
  throw TestFailure('Esperava exceção${reason == null ? '' : ': $reason'}');
}

String _show(Object? v) => v is String ? '"$v"' : '$v';

/// Roda os testes registrados; [filter] limita pelo nome.
Future<void> runTests({String? filter}) async {
  var ok = 0, fail = 0;
  final sw = Stopwatch()..start();
  for (final (name, body) in _tests) {
    if (filter != null && !name.contains(filter)) continue;
    try {
      await body();
      ok++;
    } catch (e, s) {
      fail++;
      stdout.writeln('FALHOU: $name\n  $e');
      if (e is! TestFailure) stdout.writeln(s.toString().split('\n').take(6).join('\n'));
    }
  }
  _tests.clear();
  stdout.writeln('$ok passaram, $fail falharam (${sw.elapsedMilliseconds} ms)');
  if (fail > 0) exitCode = 1;
}
