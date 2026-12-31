import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'gate.dart';

const _rounds = 100;
const _steps = ['download', 'stream', 'redirect', 'cancel', 'resume'];

/// A resumed transport can restart the same GET at byte zero. No other
/// retries are expected. A followed redirect is always an extra request.
int verifiedHTTPRounds(int result, List<String> seen) {
  final stage = -result % 10;
  if (result != 1 && (result > -11 || result < -1007 || stage < 1 || stage > 7)) return 0;
  final completed = result == 1 ? _rounds : (-result ~/ 10) - 1;
  var index = 0;
  for (var round = 1; round <= completed; round++) {
    for (final step in _steps) {
      final expected = 'GET /foreground-$step?round=$round';
      if (index >= seen.length || seen[index++] != expected) return round - 1;
      if (step == 'resume' && index < seen.length && seen[index] == expected) index++;
    }
  }
  if (result == 1 && seen.length != index) return _rounds - 1;
  return completed;
}

Future<int> foregroundHTTP(DynamicLibrary library, void Function(String) log) async {
  final seen = <String>[];
  final errors = <String>[];
  var result = 0;
  var filesLeft = -1;
  HttpServer? server;
  late final int Function(int) check;

  Future<void> serve(HttpRequest request) async {
    final response = request.response;
    final round = int.tryParse(request.uri.queryParameters['round'] ?? '') ?? 0;
    final step = request.uri.path;
    seen.add('${request.method} ${request.uri}');
    var interrupted = false;
    try {
      switch (step) {
        case '/foreground-download':
          response.write('gate0 download $round\n');
        case '/foreground-stream':
          response.bufferOutput = false;
          response.write('gate0 stream $round first\n');
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 2));
          response.write('gate0 stream $round second\n');
        case '/foreground-redirect':
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:${server!.port}/foreground-target?round=$round');
        case '/foreground-cancel':
        case '/foreground-resume':
          // Never finish before Swift has received the prefix and acted on
          // that task. This also works on a slow device under memory tracing.
          const half = 16384;
          final release = round * 2 - (step == '/foreground-cancel' ? 1 : 0);
          response.contentLength = 2 * half;
          response.bufferOutput = false;
          response.add(Uint8List(half)..fillRange(0, half, round));
          await response.flush();
          final wait = Stopwatch()..start();
          while (check(-1) < release && result == 0 && wait.elapsed < const Duration(seconds: 7)) {
            await Future<void>.delayed(const Duration(milliseconds: 2));
          }
          // Cancellation or a restart can close the original connection.
          interrupted = check(-1) >= release;
          response.add(Uint8List(half)..fillRange(0, half, round + 100));
        default:
          response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    } catch (error) {
      if (interrupted && (error is SocketException || error is HttpException)) return;
      errors.add('$step ${error.runtimeType}');
    }
  }

  try {
    check = library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_foreground_http');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(serve, onError: (Object error) => errors.add('${error.runtimeType}'));
    result = check(server.port);
    final clock = Stopwatch()..start();
    while (result == 0 && clock.elapsed < const Duration(seconds: 90)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      result = check(0);
    }
    filesLeft = check(-2);
  } catch (error) {
    errors.add('${error.runtimeType}');
  } finally {
    await server?.close(force: true);
  }
  final failed = errors.isNotEmpty || (result == 1 && filesLeft != 0);
  final passed = failed ? 0 : verifiedHTTPRounds(result, seen);
  final info = 'Swift=$result requests=${seen.length} filesLeft=$filesLeft errors=$errors';
  log('GATE foreground-http info $info');
  for (var round = 1; round <= passed; round++) {
    log('GATE foreground-http round-$round PASS download stream redirect cancel resume lifetime');
  }
  if (passed < _rounds) log('GATE foreground-http round-${passed + 1} FAIL $info');
  log('GATE foreground-http DONE $passed/$_rounds');
  return passed;
}

Future<void> checkForegroundHTTP() async {
  final passed = await foregroundHTTP(gate.library, gate.log);
  gate.result.value = 'GATE foreground-http DONE $passed/$_rounds';
}

Future<int> downloadFileProbe(DynamicLibrary library, void Function(String) log) async {
  final clock = Stopwatch()..start();
  var flags = 0;
  var files = 0;
  try {
    final check = library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_download_files');
    var result = check(1);
    while (result == 0 && clock.elapsed < const Duration(seconds: 55)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      result = check(0);
    }
    files = check(-1);
    if (result > 0) flags = result;
    if (result == 0) log('GATE download-files info timeout');
  } catch (error) {
    log('GATE download-files info ${error.runtimeType}');
  }
  const checks = ['parallel', 'descriptor-reuse', 'cleanup'];
  var passed = 0;
  for (var index = 0; index < checks.length; index++) {
    final ok = flags & (1 << index) != 0;
    if (ok) passed++;
    log('GATE download-files ${checks[index]} ${ok ? "PASS" : "FAIL"} files=$files ms=${clock.elapsedMilliseconds}');
  }
  log('GATE download-files DONE $passed/3');
  return passed;
}

Future<void> checkDownloadFiles() async {
  final passed = await downloadFileProbe(gate.library, gate.log);
  gate.result.value = 'GATE download-files DONE $passed/3';
}

const _redirectCount = 600;

Future<int> redirectRace(DynamicLibrary library, void Function(String) log) async {
  final clock = Stopwatch()..start();
  final sources = <int>{};
  final targets = <int>{};
  final errors = <String>[];
  var result = 0;
  HttpServer? server;
  try {
    final check = library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_redirect_race');
    final loopback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server = loopback;
    loopback.listen((request) async {
      final parts = request.uri.pathSegments;
      final id = parts.length == 2 ? int.tryParse(parts.last) : null;
      final response = request.response;
      if (request.method != 'GET' || id == null || id < 0 || id >= _redirectCount) {
        errors.add('unexpected request');
        response.statusCode = HttpStatus.badRequest;
      } else if (parts.first == 'source') {
        if (!sources.add(id)) errors.add('duplicate source $id');
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, 'http://127.0.0.1:${loopback.port}/target/$id');
      } else if (parts.first == 'target') {
        if (!sources.contains(id) || !targets.add(id)) errors.add('unexpected target $id');
        // Never race a successful response against the cancellation. Closing
        // the server below releases any target connections still in flight.
        response.done.ignore();
        return;
      } else {
        errors.add('unexpected path');
        response.statusCode = HttpStatus.notFound;
      }
      try {
        await response.close();
      } catch (error) {
        errors.add('${error.runtimeType}');
      }
    }, onError: (Object error) => errors.add('${error.runtimeType}'));
    result = check(loopback.port);
    while (result == 0 && clock.elapsed < const Duration(seconds: 55)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      result = check(0);
    }
  } catch (error) {
    errors.add('${error.runtimeType}');
  } finally {
    await server?.close(force: true);
  }

  final early = targets.where((id) => id % 3 == 0).length;
  final complete = sources.length == _redirectCount && errors.isEmpty;
  final checks = {
    'sources': complete,
    'callbacks': result == _redirectCount,
    'cancel-before-answer': complete && result == _redirectCount && early == 0,
  };
  final passed = checks.values.where((ok) => ok).length;
  log('GATE redirect-race info Swift=$result sources=${sources.length} targets=${targets.length} '
      'earlyHits=$early ms=${clock.elapsedMilliseconds} errors=$errors');
  checks.forEach((name, ok) => log('GATE redirect-race $name ${ok ? "PASS" : "FAIL"}'));
  log('GATE redirect-race DONE $passed/3');
  return passed;
}

Future<void> checkRedirectRace() async {
  final passed = await redirectRace(gate.library, gate.log);
  gate.result.value = 'GATE redirect-race DONE $passed/3';
}
