// Gate 0, checks 2 to 6. Runs by itself, logs with the tag GATE. A release build measures speed; a debug build restarts itself.
// The Swift library outlives isolates and engines, so it keeps the test's progress.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Size;
import 'package:swift_host/swift_host.dart';

import 'checks.dart';
import 'cold.dart';
import 'defaults_cost.dart';
import 'device_audio.dart';
import 'foreground_http.dart';
import 'gate.dart';
import 'http_policy.dart';
import 'late_keyboard.dart';
import 'local_network.dart';
import 'long_list.dart';
import 'phone_probes.dart';
import 'restarts.dart';
import 'restoration_entries.dart';
import 'sheet_profile.dart';
import 'typing.dart';
import 'verdict.dart';
import 'waiting_request.dart';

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
    if (Platform.isAndroid && kind == 'late-keyboard') {
      await lateKeyboard();
      return;
    }
    if (Platform.isAndroid && kind == 'picker') {
      await gate.show(TestScene.picker);
      gate.result.value = '';
      return;
    }
    if (Platform.isAndroid && kind == 'background-task') {
      await gate.show(TestScene.backgroundTask);
      gate.result.value = '';
      return;
    }
    if (kind == 'local-data') {
      await gate.show(TestScene.localData);
      gate.result.value = '';
      return;
    }
    final probe = phoneProbes[kind];
    if ((Platform.isAndroid || kind == 'zones') && probe != null) {
      await probe();
      return;
    }
    if (Platform.isAndroid && kind == 'defaults-cost') {
      await profileDefaults(gate.defaultsCost, gate.log, (value) => gate.result.value = 'Slider $value / 60');
      return;
    }
    final defaults = RegExp(r'^defaults-(write|read)-([1-9][0-9]{0,7})$').firstMatch(kind ?? '');
    if (Platform.isAndroid && defaults != null) {
      final marker = int.parse(defaults[2]!);
      gate.defaults(defaults[1] == 'write' ? marker : -marker);
      return;
    }
    if (Platform.isAndroid && kind == 'package-bundle') {
      gate.checkPackageBundle();
      return;
    }
    if (Platform.isAndroid && kind == 'move-undo') {
      gate.moveUndo();
      return;
    }
    if (Platform.isAndroid && kind == 'download-files') {
      await checkDownloadFiles();
      return;
    }
    if (Platform.isAndroid && kind == 'redirect-race') {
      await checkRedirectRace();
      return;
    }
    if (Platform.isAndroid && kind == 'waiting-request') {
      await checkWaitingRequest();
      return;
    }
    if (Platform.isAndroid && kind == 'foreground-http') {
      await checkForegroundHTTP();
      return;
    }
    if (Platform.isAndroid && kind == 'background') {
      await backgroundTransfers();
      return;
    }
    if (Platform.isAndroid && kind == 'transfers') {
      await gate.show(TestScene.transfers);
      gate.result.value = '';
      return;
    }
    if (Platform.isAndroid && kind == 'restore-entries') {
      await restorationEntries();
      return;
    }
    if (Platform.isAndroid && kind == 'restore') {
      await gate.show(TestScene.restoration);
      gate.result.value = '';
      return;
    }
    if (Platform.isAndroid && kind == 'audio-auth') {
      await checkAudioAuthentication();
      return;
    }
    if (Platform.isAndroid && kind == 'list') {
      await checkLongList();
      return;
    }
    final sheet = sheetProfiles[kind];
    if (Platform.isAndroid && sheet != null) {
      await gate.guard('sheet-profile', () => profileSheet(sheet));
      gate.done();
      return;
    }
    if (Platform.isAndroid && kind == 'session2') {
      await gate.guard('session2', secondSession);
      gate.done();
      return;
    }
    if (kind == 'look') {
      // For the eye, beside a screenshot of tests/gate0/ios. It stays until the app is closed.
      await gate.show(TestScene.look, images: await ImageCatalog.load());
      gate.result.value = '';
      gate.log('GATE LOOK shown, not supported: ${gate.host.scene.reports}');
      return;
    }
    if (Platform.isAndroid && kind == 'network') {
      await gate.guard('network', localNetwork);
      gate.done();
      return;
    }
    if (Platform.isAndroid && kind == 'foundation') {
      await gate.show(TestScene.foundation);
      gate.result.value = '';
      return;
    }
    if (Platform.isAndroid && kind == 'media') {
      await gate.show(TestScene.media);
      gate.result.value = '';
      return;
    }
    if (kind == 'activities') {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 39177);
      server.listen((request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<meta name="viewport" content="width=device-width"><a href="gate17://done?value=17#ok">Return to Gate</a>');
        await request.response.close();
      });
      await gate.show(TestScene.activities);
      gate.result.value = '';
      return;
    }
    if (kind == 'services') {
      // It checks the pasteboard and has buttons for links, haptics and announcements (Services.swift).
      await gate.show(TestScene.services);
      gate.result.value = '';
      return;
    }
    if (kind == 'notify') {
      // Local notifications, for a person (Notify.swift).
      await gate.show(TestScene.notify);
      gate.result.value = '';
      return;
    }
    if (kind != null) return await cold(kind);
    final step = gate.progress['next'] as String? ?? 'checks';
    switch (step) {
      case 'checks':
        gate.log('GATE G0 info build=${kDebugMode ? 'debug' : 'release'} ${await gate.info()}');
        await gate.startServer();
        final only = Platform.environment['GATE_ONLY'];
        // The name, does only a release build run it by itself, and the check.
        final parts = <String, (bool, Future<void> Function())>{
          // It has run already, see main().
          if (Platform.isWindows && only == 'prepared') 'prepared': (false, () async {}),
          // First, while nothing is warm.
          'speed': (true, speed),
          if (Platform.isAndroid) 'http-policy': (false, httpPolicy),
          if (Platform.isWindows) 'chain': (false, waitChain),
          'deep': (false, deep),
          'typing': (false, typing),
          'idle': (true, idleAndSources),
          'steady': (true, steadyInput),
          'tap': (true, tapTimer),
          'hidden': (true, hidden),
          'animation': (true, animationAfterIdle),
          if (Platform.isWindows) 'recovery': (true, () => animationAfterIdle(start: AnimationStart.minimized)),
          if (Platform.isWindows) 'show': (true, () => animationAfterIdle(start: AnimationStart.hidden)),
          'closes': (false, closes),
        };
        for (final name in selectParts(only, parts.map((name, part) => MapEntry(name, part.$1)), isDebug: kDebugMode, canRestart: canRestart)) {
          await gate.guard(name, parts[name]!.$2);
        }
        if (only != null && !only.split(',').contains('restarts')) {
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
