import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/missing.dart';

void main() {
  Future<(bool, List<String>)> follow(List<List<String>> steps) async {
    final lines = <String>[];
    var index = 0;
    final isLost = await followMissing(
      missing: () => steps[index < steps.length - 1 ? index++ : index],
      log: lines.add,
      sinceLastRestart: Stopwatch()..start(),
      limit: const Duration(milliseconds: 30),
      step: const Duration(milliseconds: 1),
    );
    return (isLost, lines);
  }

  test('all came while the memory was written: there is still a verdict', () async {
    final (isLost, lines) = await follow([[]]);
    expect(isLost, isFalse);
    expect(lines.single, endsWith('all have come: LATE'));
  });

  test('they come one after the other: late', () async {
    final (isLost, lines) = await follow([['http, not started: 1-2'], ['http, not started: 2'], []]);
    expect(isLost, isFalse);
    expect(lines, hasLength(3));
    expect(lines.last, endsWith('all have come: LATE'));
  });

  test('one never comes: lost', () async {
    final (isLost, lines) = await follow([['task, not started: 7']]);
    expect(isLost, isTrue);
    expect(lines.last, endsWith('still missing: LOST'));
  });
}
