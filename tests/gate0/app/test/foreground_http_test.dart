import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/foreground_http.dart';
import 'package:gate0/waiting_request.dart';

void main() {
  test('loopback counts fail on a followed redirect, duplicate, missing request or failed session', () {
    final calls = [
      for (var round = 1; round <= 100; round++)
        for (final step in ['download', 'stream', 'redirect', 'cancel', 'resume']) 'GET /foreground-$step?round=$round',
    ];
    expect(verifiedHTTPRounds(1, calls), 100);
    expect(verifiedHTTPRounds(1, [...calls, 'GET /foreground-target?round=100']), 99);
    expect(verifiedHTTPRounds(1, [...calls]..insert(10, calls[9])..insert(10, calls[9])), 2);
    expect(verifiedHTTPRounds(1, [...calls]..removeAt(250)), 50);
    expect(verifiedHTTPRounds(1, [...calls]..insert(5, calls[4])), 100);
    expect(verifiedHTTPRounds(1, [...calls]..insert(3, calls[3])), 0);
    expect(verifiedHTTPRounds(-723, calls), 71);
    expect(verifiedHTTPRounds(-895, calls), 88);
    expect(verifiedHTTPRounds(-996, calls), 98);
    expect(verifiedHTTPRounds(-1007, calls), 99);
    expect(verifiedHTTPRounds(-1004, calls), 99);
    expect(verifiedHTTPRounds(-2, calls), 0);
    expect(verifiedHTTPRounds(0, calls), 0);
  });

  test('waiting requests fail on excess CPU, late replies or invalid clocks', () {
    expect(waitingReplyOK(100000000, 1000000000, 250000000), isTrue);
    expect(waitingReplyOK(100000001, 1000000000, 0), isFalse);
    expect(waitingReplyOK(0, 1000000000, 250000001), isFalse);
    expect(waitingReplyOK(0, 1000000000, -1), isFalse);
    expect(waitingReplyOK(-1, 1000000000, 0), isFalse);
    expect(waitingReplyOK(0, 0, 0), isFalse);
  });

  test('only time on the same Flutter 1.io thread is excluded from the 10% limit', () {
    String stat(String name) => '84 ($name) S ${List.filled(18, 0).join(" ")} 123 0';
    for (final name in ['1.raster', '2.io', '1.io worker', 'curl']) {
      expect(engineIO(stat(name), (_) => fail('unexpected clock')), isNull);
    }
    expect(engineIO('84 (1.io) S', (_) => 0), isNull);
    expect(engineIO(stat('1.io'), (_) => -1), isNull);
    final first = engineIO(stat('1.io'), (tid) {
      expect(tid, 84);
      return 500;
    });
    expect(first, (tid: 84, birth: 123, ns: 500));
    final last = engineIO(stat('1.io'), (_) => 2100000500);
    bool passes(int total) => waitingReplyOK(total - (engineIONs(total, first, last) ?? 0), 5000000000, 0);
    expect(passes(2215000000), isTrue); // 2.1 s startup plus 2.3% of a core.
    expect(passes(2600000001), isFalse); // The client still exceeded its budget.
    expect(engineIONs(100, first, last), isNull);
    expect(engineIONs(100, first, null), isNull);
    expect(engineIONs(100, first, (tid: 85, birth: 123, ns: 550)), isNull);
    expect(engineIONs(100, first, (tid: 84, birth: 124, ns: 550)), isNull);
    expect(engineIONs(100, first, (tid: 84, birth: 123, ns: 400)), isNull);
  });

  final path = Platform.environment['GATE0_LIBRARY'];
  test('the Gate clock reads a live Linux thread and rejects a missing one', () {
    final clock = DynamicLibrary.open(path!).lookupFunction<Int64 Function(Int32), int Function(int)>('gate0_waiting_clock');
    expect(clock(pid), greaterThanOrEqualTo(0));
    expect(clock(9999999), -1);
  }, skip: path == null || !Platform.isLinux);

  test('600 redirect decisions race cancellation without following an already cancelled request', () async {
    final lines = <String>[];
    final passed = await redirectRace(DynamicLibrary.open(path!), lines.add);
    printOnFailure(lines.join('\n'));
    expect(passed, 3);
    expect(lines.first, contains('Swift=600 sources=600'));
    expect(lines.first, contains('earlyHits=0'));
    expect(lines.first, contains('errors=[]'));
    expect(lines.last, 'GATE redirect-race DONE 3/3');
  }, skip: path == null || !Platform.isLinux, timeout: const Timeout(Duration(minutes: 1)));

  test('eight threads create and retire 8192 download files and safely reuse a descriptor', () async {
    final lines = <String>[];
    final passed = await downloadFileProbe(DynamicLibrary.open(path!), lines.add);
    printOnFailure(lines.join('\n'));
    expect(passed, 3);
    expect(lines.first, contains('files=8192'));
    expect(lines.last, 'GATE download-files DONE 3/3');
  }, skip: path == null || !Platform.isLinux, timeout: const Timeout(Duration(minutes: 1)));

  test('loopback waits spend less than a tenth of one core and replies arrive promptly', () async {
    final lines = <String>[];
    final passed = await waitingRequest(DynamicLibrary.open(path!), lines.add);
    printOnFailure(lines.join('\n'));
    expect(passed, 12);
    expect(lines, hasLength(13));
    expect(lines.first, startsWith('GATE waiting-request new PASS'));
    expect(lines.first, contains('ioCpu=unavailable'));
    expect(lines[1], startsWith('GATE waiting-request upload PASS'));
    expect(lines.where((line) => line.contains('poll-') && line.contains(' PASS ')), hasLength(10));
    expect(lines.last, 'GATE waiting-request DONE 12/12');
  }, skip: path == null || !Platform.isLinux, timeout: const Timeout(Duration(minutes: 1)));

  test('100 rounds of delegated downloads, byte streams, redirect cancellation, interruption and resume', () async {
    final library = DynamicLibrary.open(path!);
    final lines = <String>[];
    final passed = await foregroundHTTP(library, lines.add);
    printOnFailure(lines.join('\n'));
    expect(passed, 100);
    expect(lines.first, contains('Swift=1'));
    expect(lines.first, contains('filesLeft=0 errors=[]'));
    expect(lines.where((line) => line.contains(' PASS ')), hasLength(100));
    expect(lines.last, 'GATE foreground-http DONE 100/100');
  }, skip: path == null, timeout: const Timeout(Duration(minutes: 2)));
}
