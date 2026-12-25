import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/verdict.dart';

void main() {
  const parts = {'speed': true, 'deep': false, 'closes': false};
  List<String> select(String? only, {bool isDebug = true, bool canRestart = true}) => selectParts(only, parts, isDebug: isDebug, canRestart: canRestart);

  test('without GATE_ONLY a debug build leaves the speed out', () {
    expect(select(null), ['deep', 'closes']);
    expect(select(null, isDebug: false, canRestart: false), ['speed', 'deep', 'closes']);
  });

  test('GATE_ONLY', () {
    expect(select('closes,speed'), ['speed', 'closes']);
    expect(select('restarts'), isEmpty);
    expect(() => select('close'), throwsArgumentError, reason: 'a name with a mistake');
    expect(() => select('speed,close'), throwsArgumentError);
    expect(() => select(''), throwsArgumentError);
    expect(() => select('restarts', canRestart: false), throwsArgumentError, reason: 'a release build on Windows');
  });

  test('a run without checks is not good', () {
    expect(isGood(passed: 0, total: 0), isFalse);
    expect(isGood(passed: 1, total: 2), isFalse);
    expect(isGood(passed: 2, total: 2), isTrue);
  });
}
