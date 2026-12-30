import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'gate.dart';

// HTTPPolicy.swift assigns bits 13 and 14 to the two background checks.
// A Swift success also requires exactly one request at the local server.
const _background = {'background-download': 13, 'background-upload': 14};

Map<String, bool> backgroundResults(int result, Map<String, int> transfers) {
  final mask = _background.values.fold(0, (value, bit) => value | (1 << bit));
  final complete = result == 1 || (result < 0 && (-result & ~mask) == 0);
  return {
    for (final entry in _background.entries)
      entry.key: complete && transfers[entry.key] == 1 && (result == 1 || (-result & (1 << entry.value)) == 0),
  };
}

Future<void> backgroundTransfers() async {
  var passed = 0;
  try {
    final (result, transfers) = await _runPolicy(backgroundOnly: true);
    for (final entry in backgroundResults(result, transfers).entries) {
      if (entry.value) passed++;
      gate.log('GATE background ${entry.key} ${entry.value ? 'PASS' : 'FAIL'} Swift=$result requests=${transfers[entry.key] ?? 0}');
    }
  } catch (error) {
    gate.log('GATE background run FAIL ${error.runtimeType}');
  }
  final summary = 'GATE background DONE $passed/${_background.length}';
  gate.log(summary);
  gate.result.value = summary;
}

Future<void> httpPolicy() async {
  await _runPolicy(backgroundOnly: false);
}

Future<(int, Map<String, int>)> _runPolicy({required bool backgroundOnly}) async {
  final check = gate.library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_http_policy');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  // Bit order is shared with HTTPPolicy.swift. No URL or credential values in diagnostics.
  final names = [
    'control', 'session', 'task', 'callback', 'bytes', 'response', 'permit', 'plain', 'shared', 'configured', 'same',
    'upload', 'websocket', ..._background.keys,
  ];
  const follows = {'control', 'permit', 'plain', 'shared', 'configured', 'same'};
  final origins = <String, int>{}, targets = <String, int>{}, credentials = <String, int>{};
  final transfers = <String, int>{};
  final sockets = <WebSocket>{};
  void count(Map<String, int> ledger, String key) => ledger[key] = (ledger[key] ?? 0) + 1;
  final requests = server.listen((request) async {
    final response = request.response;
    final name = request.uri.queryParameters['case'] ?? '';
    final authorized = request.headers.value(HttpHeaders.authorizationHeader) == 'Bearer test-only';
    switch (request.uri.path) {
      case '/policy-redirect':
        response.statusCode = authorized ? HttpStatus.found : HttpStatus.badRequest;
        if (authorized) count(origins, name);
        final host = name == 'same' ? '127.0.0.1' : 'localhost';
        response.headers.set(HttpHeaders.locationHeader, 'http://$host:${server.port}/policy-target?case=$name');
        response.write('moved');
      case '/policy-target':
        count(targets, name);
        if (request.headers[HttpHeaders.authorizationHeader] != null) count(credentials, name);
        response.write('reachable');
      case '/policy-response':
        response.write('must not be read');
      case '/policy-upload':
        var length = 0;
        var intact = true;
        await for (final part in request) {
          length += part.length;
          if (part.any((byte) => byte != 117)) intact = false;
        }
        if (!intact || request.method != 'POST') {
          response.statusCode = HttpStatus.badRequest;
        } else {
          count(transfers, name);
          response.write(length);
        }
      case '/policy-download':
        count(transfers, name);
        response.write('downloaded by WorkManager');
      case '/policy-socket':
        final socket = await WebSocketTransformer.upgrade(request);
        count(transfers, name);
        sockets.add(socket);
        try {
          await for (final message in socket) {
            socket.add(message);
          }
        } finally {
          sockets.remove(socket);
        }
        return;
      default:
        response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  });
  try {
    check(backgroundOnly ? -server.port : server.port);
    final elapsed = Stopwatch()..start();
    var result = check(0);
    while (result == 0 && elapsed.elapsed < const Duration(seconds: 65)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      result = check(0);
    }
    if (backgroundOnly) return (result, transfers);
    final failures = <String>[];
    for (final (i, name) in names.indexed) {
      if (result < 0 && (-result & (1 << i)) != 0) failures.add('$name:swift');
      if (i >= 11) {
        if (transfers[name] != 1) failures.add('$name:request-count');
        continue;
      }
      if ((origins[name] ?? 0) != (name == 'control' || name == 'response' ? 0 : 1)) failures.add('$name:origin');
      if ((targets[name] ?? 0) != (follows.contains(name) ? 1 : 0)) failures.add('$name:target');
      if ((credentials[name] ?? 0) != (name == 'same' ? 1 : 0)) failures.add('$name:authorization');
    }
    if (targets.keys.any((name) => !names.contains(name))) failures.add('unexpected-target');
    gate.check('http-policy', result == 1 && failures.isEmpty,
        'Swift=$result failures=${failures.join(",")} authorized-origins=${origins.length} targets=${targets.length}');
    return (result, transfers);
  } finally {
    for (final socket in sockets.toList()) {
      unawaited(socket.close());
    }
    await server.close(force: true);
    await requests.cancel();
  }
}
