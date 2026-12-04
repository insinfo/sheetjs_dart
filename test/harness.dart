/// Minimal test runner, so the package does not depend on `package:test`.
///
/// Usage: `group('name', () { test('case', () { expect(a, b); }); });` and, in
/// the file's `main`, `await runTests();`. The process exits with code 1 if any
/// test fails.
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
    throw TestFailure('Expected: ${_show(expected)}\n'
        '  Actual:   ${_show(actual)}'
        '${reason == null ? '' : '\n  Reason:   $reason'}');
  }
}

void expectTrue(bool cond, [String? reason]) {
  if (!cond) throw TestFailure('Condition is false${reason == null ? '' : ': $reason'}');
}

void expectThrows(void Function() body, [String? reason]) {
  try {
    body();
  } catch (_) {
    return;
  }
  throw TestFailure('Expected an exception${reason == null ? '' : ': $reason'}');
}

String _show(Object? v) => v is String ? '"$v"' : '$v';

/// Runs the registered tests; [filter] restricts them by name.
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
      stdout.writeln('FAILED: $name\n  $e');
      if (e is! TestFailure) stdout.writeln(s.toString().split('\n').take(6).join('\n'));
    }
  }
  _tests.clear();
  stdout.writeln('$ok passed, $fail failed (${sw.elapsedMilliseconds} ms)');
  if (fail > 0) exitCode = 1;
}
