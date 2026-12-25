// Gate 0, checks 2 to 6. Runs by itself, logs with the tag GATE. A release build measures speed; a debug build restarts itself.
// The Swift library outlives isolates and engines, so it keeps the test's progress.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Size;
import 'package:swift_host/swift_host.dart';

import 'checks.dart';
import 'cold.dart';
import 'gate.dart';
import 'restarts.dart';
import 'typing.dart';

Future<void> main() async {
  if (Platform.isWindows) startLoad ??= SystemLoad();
  SwiftHostBinding.ensureInitialized();
  // A release build says nothing about them itself.
  FlutterError.onError = (details) => gate.check('flutter-error', false, '${details.exceptionAsString()} ${details.stack.toString().split('\n').take(4).join(' ')}');
  PlatformDispatcher.instance.onError = (error, stack) {
    gate.check('uncaught-error', false, '$error ${stack.toString().split('\n').take(4).join(' ')}');
    return true;
  };
  // Before the first use of `gate`, which TestView makes: it opens the library, and the preparation starts.
  if (Platform.isWindows && Platform.environment['GATE_ONLY'] == 'prepared') {
    try {
      await prepared();
    } catch (error) {
      gate.check('3i-wait-chain-before-attach', false, '$error');
    }
  }
  runApp(const TestView());
  WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
}

Future<void> _run() async {
  try {
    final kind = await Gate.cold();
    if (kind != null) return await cold(kind);
    final step = gate.progress['next'] as String? ?? 'checks';
    switch (step) {
      case 'checks':
        gate.log('GATE G0 info build=${kDebugMode ? 'debug' : 'release'} ${await gate.info()}');
        await gate.startServer();
        final only = Platform.environment['GATE_ONLY']?.split(',');
        for (final (name, isForRelease, check) in <(String, bool, Future<void> Function())>[
          // First, while nothing is warm.
          ('speed', true, speed),
          if (Platform.isWindows) ('chain', false, waitChain),
          ('deep', false, deep),
          ('typing', false, typing),
          ('idle', true, idleAndSources),
          ('steady', true, steadyInput),
          ('tap', true, tapTimer),
          ('hidden', true, hidden),
          ('animation', true, animationAfterIdle),
          ('closes', false, closes),
        ]) {
          if (only == null ? isForRelease && kDebugMode : !only.contains(name)) continue;
          await gate.guard(name, check);
        }
        if (only != null && !only.contains('restarts')) {
          if (gate.waitMode != null) await gate.guard('4f-nothing-lost', gate.checkLedger);
          gate.done();
          return;
        }
        await startRestarts();
      case 'restarts':
        await afterRestart();
    }
  } catch (error, stack) {
    gate.check('exception', false, '$error ${stack.toString().split('\n').take(8).join(' ')}');
    gate.done();
  }
}
