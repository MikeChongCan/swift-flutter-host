import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'gate.dart';

const _checks = 12;

String _name(int index) => switch (index) {
  0 => 'new',
  1 => 'upload',
  _ => 'poll-${index - 1}',
};

bool waitingReplyOK(int cpuNs, int elapsedNs, int deliveryNs) =>
    elapsedNs > 0 && cpuNs >= 0 && cpuNs * 10 <= elapsedNs && deliveryNs >= 0 && deliveryNs <= 250000000;

Future<int> waitingRequest(DynamicLibrary library, void Function(String) log) async {
  var passed = 0;
  var step = 0;
  HttpServer? server;
  try {
    final clock = library.lookupFunction<Int64 Function(Int32), int Function(int)>('gate0_waiting_clock');
    final start = library.lookupFunction<Void Function(Int32, Int32), void Function(int, int)>('gate0_waiting_request');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = StreamIterator(server);

    Future<HttpRequest> read(int index) async {
      if (!await requests.moveNext().timeout(const Duration(seconds: 10))) throw StateError('missing request');
      final request = requests.current;
      final upload = index == 1;
      if (request.uri.path != '/waiting/$index' || request.method != (upload ? 'POST' : 'GET')) {
        throw StateError('unexpected request ${request.method} ${request.uri}');
      }
      final bytes = await request.fold<int>(0, (n, data) => n + data.length).timeout(const Duration(seconds: 10));
      if (bytes != (upload ? 200000 : 0)) throw StateError('body length $bytes');
      return request;
    }

    Future<void> replyTo(HttpRequest request, int index) async {
      final response = request.response;
      // Reuse the first connection for the upload. Each poll gets a new one.
      response.persistentConnection = index == 0;
      final reply = 'ok $index';
      response.contentLength = reply.length;
      response.write(reply);
      await response.close();
    }

    start(server.port, _checks);
    var current = await read(0);
    for (; step < _checks; step++) {
      final seconds = step == 0 ? 5 : (step == 1 ? 2 : 1);
      final began = clock(0);
      final cpu = clock(1);
      // Simulate an idle server only after the request body has arrived.
      await Future<void>.delayed(Duration(seconds: seconds));
      final used = clock(1) - cpu;
      final released = clock(0);
      final elapsed = released - began;
      if (cpu < 0 || used < 0 || began < 0 || elapsed <= 0) throw StateError('invalid process or monotonic clock');
      await replyTo(current, step);

      // The next request includes the time Swift received this response.
      current = await read(step + 1);
      final delivery = int.parse(current.headers.value('X-Received-Ns')!) - released;
      if (step + 1 == _checks) {
        await replyTo(current, _checks);
        await requests.cancel();
      }
      final percent = 100 * used / elapsed;
      final ok = waitingReplyOK(used, elapsed, delivery);
      if (ok) passed++;
      log('GATE waiting-request ${_name(step)} ${ok ? "PASS" : "FAIL"} '
          'cpu=${percent.toStringAsFixed(2)}% waitMs=${elapsed ~/ 1000000} deliveryMs=${(delivery / 1e6).toStringAsFixed(2)}');
    }
  } catch (error) {
    log('GATE waiting-request ${_name(step)} FAIL $error');
  } finally {
    await server?.close(force: true);
  }
  log('GATE waiting-request DONE $passed/$_checks');
  return passed;
}

Future<void> checkWaitingRequest() async {
  gate.result.value = 'Measuring CPU while waiting for network replies';
  final passed = await waitingRequest(gate.library, gate.log);
  gate.result.value = 'GATE waiting-request DONE $passed/$_checks';
}
