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

  test('only the Windows show probes require a first frame within 200 ms', () {
    const limit = Duration(milliseconds: 200), late = Duration(microseconds: 200001);
    expect(firstFrameOnTime(null, afterShow: true), isFalse);
    expect(firstFrameOnTime(limit, afterShow: true), isTrue);
    expect(firstFrameOnTime(late, afterShow: true), isFalse);
    expect(firstFrameOnTime(null, afterShow: false), isTrue);
    expect(firstFrameOnTime(late, afterShow: false), isTrue);
  });

  test('one lost, doubled, wrong or never asked answer is seen', () {
    Map<String, dynamic> part({int asked = 60, int came = 60, int twice = 0, int errors = 0}) => {'asked': asked, 'came': came, 'twice': twice, 'errors': errors};
    bool judge(Map<String, dynamic> http) => isNothingLost({'queue': part(), 'http': http}, ['queue', 'http']);
    expect(judge(part()), isTrue);
    expect(judge(part(came: 59)), isFalse, reason: 'GATE_CONTROL=drop');
    expect(judge(part(twice: 1)), isFalse);
    expect(judge(part(errors: 1)), isFalse);
    expect(judge(part(asked: 0, came: 0)), isFalse);
    expect(isNothingLost({'queue': part()}, ['queue', 'http']), isFalse);
    expect(isNothingLost({}, []), isFalse);
  });
}
