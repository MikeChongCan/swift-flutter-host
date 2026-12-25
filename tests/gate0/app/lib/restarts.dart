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

/// What is still to do, in order. A release build has no hot restart. GATE_WAIT counts answers of a server that ends with its engine, so it
/// does not go with new engines.
List<String> get _kinds => [if (kDebugMode) 'restart', if (Platform.isAndroid && gate.waitMode == null) ...['recreate', 'replace']];
bool get canRestart => _kinds.isNotEmpty;
int _times(String kind) => kind == 'restart' ? _count : _count ~/ 2;

Future<void> startRestarts() async {
  gate.progress
    ..['next'] = 'restarts'
    ..['kind'] = 0
    ..['index'] = 0
    ..['failures'] = <String>[]
    ..['worst'] = ''
    ..['isCounted'] = false;
  await _next();
}

/// In the new isolate.
Future<void> afterRestart() async {
  final progress = gate.progress, kind = _kinds[progress['kind'] as int], index = progress['index'] as int;
  final failures = progress['failures'] as List, isForced = kind == 'restart' && progress['forced'] == true;
  progress['forced'] = false;
  var text = '', order = '';
  try {
    // Before the new session: is the old one's wake still out?
    final left = gate.pump().outstanding;
    await gate.startServer();
    await gate.show(TestScene.life);
    if (Platform.isAndroid) await gate.platform('attached');
    gate.startSources(10, 0.1);
    await wait(1400);
    final bool isPassed;
    (isPassed, text) = gate.waitsLong ? await gate.awaitSources(10) : gate.readSources(10);
    final pump = gate.pump(), works = isPassed && pump.extra == 0;
    if (!works) failures.add('#$index $text pump $pump');
    if (kind != 'restart') {
      // The check is about this order, so another one is a failure.
      order = await gate.engines();
      final isFirstEnded = RegExp(r'^end \d+, attach \d+$').hasMatch(order), isFirstStarted = RegExp(r'^attach \d+, end \d+$').hasMatch(order);
      if (!(kind == 'recreate' ? isFirstEnded : isFirstStarted)) failures.add('#$index order "$order"');
    }
    // Only if the new session works with the old one's wake still out.
    if (isForced) gate.check(_forcedCheck, left == 1 && works, 'outstanding=$left, then $text');
  } catch (error, stack) {
    text = 'exception $error ${'$stack'.split('\n').take(4).join(' ')}';
    failures.add('#$index $text');
    if (isForced) gate.check(_forcedCheck, false, text);
  }
  progress['index'] = index + 1;
  gate.log('GATE G0 info $kind ${index + 1}/${_times(kind)} $text${order.isEmpty ? '' : ' order: $order'}');
  if (index + 1 == _times(kind)) {
    gate.check(_checks[kind]!, failures.isEmpty, failures.isEmpty ? '${_times(kind)} times, pump ${gate.pump()}' : failures.join('; '));
    _nextKind();
  }
  await _next();
}

const _forcedCheck = '4c-restart-between-wake-and-drain';
const _checks = {'restart': '4b-hot-restarts', 'recreate': '4d-engine-ends-then-starts', 'replace': '4e-engine-starts-then-ends'};

void _nextKind() => gate.progress
  ..['kind'] = (gate.progress['kind'] as int) + 1
  ..['index'] = 0
  ..['failures'] = <String>[];

/// Ends this isolate and starts the next one. If that cannot be done, this kind is a FAIL and the next kind gets its turn.
Future<void> _next() async {
  await _countAfterHotRestarts();
  while (gate.progress['kind'] as int < _kinds.length) {
    final kind = _kinds[gate.progress['kind'] as int];
    try {
      if (gate.shown.value == null) await gate.show(TestScene.life);
      gate.save();
      // Work is in flight when the session ends.
      gate.startSources(50, 0.01);
      gate.host.perform(gate.disturb);
      if (kind == 'restart') {
        await _hotRestart(force: gate.progress['index'] == _count ~/ 2);
      } else {
        await gate.platform(kind);
      }
      await Future<void>.delayed(const Duration(seconds: 20));
      throw StateError('no $kind after 20 seconds');
    } catch (error, stack) {
      gate.check(_checks[kind]!, false, 'exception at #${gate.progress['index']} $error ${'$stack'.split('\n').take(4).join(' ')}');
      gate.progress['forced'] = false;
      _nextKind();
      await _countAfterHotRestarts();
    }
  }
  // A release build has no hot restarts, but GATE_WAIT always counts.
  if (gate.waitMode != null && gate.progress['isCounted'] != true) await gate.guard('4f-nothing-lost', gate.checkLedger);
  gate.done();
}

/// 4b only asks whether the new session works: it counts its own answers. Here everything that the sessions before had asked for must have
/// come too. Before the first new engine, because the server for the web answers ends with its engine.
Future<void> _countAfterHotRestarts() async {
  if (!kDebugMode || gate.progress['kind'] != 1 || gate.progress['isCounted'] == true) return;
  gate.progress['isCounted'] = true;
  await gate.guard('4f-nothing-lost', gate.checkLedger);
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
  if (!await messages.moveNext().timeout(const Duration(seconds: 15))) throw StateError('no helper');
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
