import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'gate.dart';

// Check 4: real debug hot restarts, without a detach, and new engines. After each one the new session must work.

const _count = 20;

/// What is still to do, in order. A release build has no hot restart.
List<String> get _kinds => [if (kDebugMode) 'restart', if (Platform.isAndroid) ...['recreate', 'replace']];
int _times(String kind) => kind == 'restart' ? _count : _count ~/ 2;

Future<void> startRestarts() async {
  gate.progress
    ..['next'] = 'restarts'
    ..['kind'] = 0
    ..['index'] = 0
    ..['failures'] = <String>[]
    ..['worst'] = '';
  await _next();
}

/// In the new isolate.
Future<void> afterRestart() async {
  final progress = gate.progress, kind = _kinds[progress['kind'] as int], index = progress['index'] as int;
  // Before the new session: is the old one's wake still out?
  final left = gate.pump();
  if (kind == 'restart' && progress['forced'] == true) {
    gate.check('4c-restart-between-wake-and-drain', left.outstanding == 1, 'outstanding=${left.outstanding}');
    progress['forced'] = false;
  }
  await gate.startServer();
  await gate.show(TestScene.life);
  gate.startSources(10, 0.1);
  await wait(1400);
  final (isPassed, text) = gate.readSources(10);
  final pump = gate.pump();
  if (!isPassed || pump.maxOutstanding > 1) (progress['failures'] as List).add('#$index $text pump $pump');
  var order = '';
  if (kind != 'restart') {
    // The check is about this order, so another one is a failure.
    order = await gate.engines();
    final isFirstEnded = RegExp(r'^end \d+, start \d+$').hasMatch(order), isFirstStarted = RegExp(r'^start \d+, end \d+$').hasMatch(order);
    if (!(kind == 'recreate' ? isFirstEnded : isFirstStarted)) (progress['failures'] as List).add('#$index order "$order"');
  }
  progress['index'] = index + 1;
  gate.log('GATE G0 info $kind ${index + 1}/${_times(kind)} $text${order.isEmpty ? '' : ' order: $order'}');
  if (index + 1 == _times(kind)) {
    final failures = progress['failures'] as List;
    final name = const {'restart': '4b-hot-restarts', 'recreate': '4d-engine-ends-then-starts', 'replace': '4e-engine-starts-then-ends'}[kind]!;
    gate.check(name, failures.isEmpty, failures.isEmpty ? '${_times(kind)} times, pump $pump' : failures.join('; '));
    progress
      ..['kind'] = (progress['kind'] as int) + 1
      ..['index'] = 0
      ..['failures'] = <String>[];
  }
  await _next();
}

Future<void> _next() async {
  final kind = gate.progress['kind'] as int;
  if (kind == _kinds.length) {
    gate.done();
    return;
  }
  gate.save();
  // Work is in flight when the session ends.
  gate.startSources(50, 0.01);
  gate.host.perform(gate.disturb);
  if (_kinds[kind] == 'restart') {
    await _hotRestart(force: gate.progress['index'] == _count ~/ 2);
  } else {
    await gate.platform(_kinds[kind]);
  }
}

// MARK: Hot restart, as `flutter run` does it: `_flutter.runInView` of the VM service

/// `force`: this isolate stays busy from before the request until after the next wake, so the restart comes between the two.
Future<void> _hotRestart({required bool force}) async {
  final info = await Service.getInfo(), uri = info.serverUri;
  if (uri == null) throw StateError('no VM service');
  final folder = Directory('${Directory.systemTemp.path}/restart')..createSync(recursive: true);
  final kernel = File('${folder.path}/kernel_blob.bin');
  // The program of this very build.
  if (!kernel.existsSync() || gate.progress['kernel'] != true) {
    final data = await rootBundle.load('kernel_blob.bin');
    kernel.writeAsBytesSync(Uint8List.sublistView(data), flush: true);
    gate.progress['kernel'] = true;
  }
  final ready = ReceivePort();
  await Isolate.spawn(_requestRestart, (uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(), kernel.uri.toString(), folder.uri.toString(), ready.sendPort));
  final messages = StreamIterator(ready);
  await messages.moveNext();
  final go = messages.current as SendPort;
  gate.progress['forced'] = force;
  gate.save();
  if (force) {
    // First everything that is under way ends. Then the request arrives, and after it a wake from another thread; both wait for this
    // isolate, and the restart is first.
    gate.wakeLater(0);
    await wait(1000);
    gate.wakeLater(0.4);
    go.send(null);
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 600) {}
  } else {
    go.send(null);
  }
  await Future<void>.delayed(const Duration(seconds: 20));
  throw StateError('no restart after 20 seconds');
}

/// On its own thread: connects, says it is ready, and asks when told.
Future<void> _requestRestart((String, String, String, SendPort) arguments) async {
  final (uri, script, assets, ready) = arguments;
  final socket = await WebSocket.connect(uri), answers = StreamIterator(socket);
  Future<Map<String, dynamic>> call(String method, Map<String, Object?> parameters) async {
    socket.add(jsonEncode({'jsonrpc': '2.0', 'id': method, 'method': method, 'params': parameters}));
    while (await answers.moveNext()) {
      final answer = jsonDecode(answers.current as String) as Map<String, dynamic>;
      if (answer['id'] == method) return answer;
    }
    throw StateError('the VM service closed the connection');
  }

  final views = await call('_flutter.listViews', {});
  final view = (((views['result'] as Map)['views'] as List).first as Map)['id'];
  final go = ReceivePort();
  ready.send(go.sendPort);
  await go.first;
  final answer = await call('_flutter.runInView', {'viewId': view, 'mainScript': script, 'assetDirectory': assets}).timeout(const Duration(seconds: 15));
  if (answer.containsKey('error')) stderr.writeln('restart: ${answer['error']}');
  await socket.close();
  Isolate.exit();
}
