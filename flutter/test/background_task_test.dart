import 'dart:async';
import 'dart:ui' show AppLifecycleState, channelBuffers;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('a worker losing the engine claim never runs app setup', (tester) async {
    final native = FakeLibrary(null);
    var setups = 0;
    expect(SwiftHost.attachBackground(native, () => setups++, 4), isNull);
    expect(setups, 0);
    expect(native.attachedPhase, isNull);
    final window = SwiftHost.attach(native);
    addTearDown(window.close);
    native.mayStartBackground = true;
    expect(SwiftHost.attachBackground(native, () => setups++, 4), isNull);
    expect(setups, 0);
    expect(SwiftHostBinding.host, same(window));
    expect(native.events, isEmpty);
  });

  testWidgets('a worker keeps its pump without frames and releases only its own session', (tester) async {
    final native = FakeLibrary(null)..mayStartBackground = true;
    var setups = 0;
    final worker = SwiftHost.attachBackground(native, () => setups++, 7)!;
    addTearDown(worker.close);
    expect(setups, 1);
    expect(native.attachedPhase, 3);
    expect(native.attachedScene, 7);
    worker.didChangeAppLifecycleState(AppLifecycleState.resumed);
    worker.frame();
    worker.drain();
    expect(native.events, isEmpty);

    final reply = Completer<void>();
    const codec = StandardMethodCodec();
    channelBuffers.push('dev.swift_host/tasks', codec.encodeMethodCall(const MethodCall('shutdown')), (_) => reply.complete());
    await tester.pump();
    await reply.future;
    expect(SwiftHostBinding.host, isNull);
    expect(native.events, ['detach 1']);
    final window = SwiftHost.attach(native);
    addTearDown(window.close);
    worker.close();
    expect(native.events, ['detach 1']);
    expect(SwiftHostBinding.host, same(window));
  });
}
