import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart';
import 'package:gate0/phone_probes.dart';
import 'package:swift_host/swift_host.dart';

import 'stress_metrics.dart';

class _Binding extends StressBinding {
  @override
  void drawFrame() {
    SwiftHostBinding.host?.frame();
    super.drawFrame();
    SwiftHostBinding.host?.frameSubmitted();
  }
}

class _LayerSample extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(10, 12);
    canvas.scale(2);
    canvas.clipRect(const Rect.fromLTWH(0, 0, 6, 8), doAntiAlias: false);
    const bounds = Rect.fromLTWH(0, 0, 12, 8);
    canvas.saveLayer(bounds, Paint()..color = const Color(0x99000000));
    canvas.drawRect(bounds, Paint()..color = const Color(0xffff0000));
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LayerSample oldDelegate) => false;
}

// A linked host exercises the real Swift graph, codec, gestures and paint.
// Widget tests without the native Gate 0 library cannot run this probe.
void main() {
  _Binding();
  testWidgets('layer recording measures device pixels before and after clipping', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 3;
    await tester.pumpWidget(CustomPaint(painter: _LayerSample()));
    // Each logical unit spans six pixels after zoom and display scale.
    expect(recordedLayerArea(), (count: 1, area: 12 * 8 * 36, visible: 6 * 8 * 36));
  });

  final scenes = phoneProbes.keys.where((name) => name.startsWith('stress-'));
  for (final key in [...scenes, 'stress-rotation-bridge']) {
    final bridge = key == 'stress-rotation-bridge';
    final links = key == 'stress-links';
    testWidgets('Gate 0 $key', (tester) async {
      SwiftHostBinding.acceptTestBinding();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      const channel = MethodChannel('gate0');
      final taps = <Offset>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'script') {
          final step = call.arguments.first;
          taps.add(Offset(step['x'], step['y']) / tester.view.devicePixelRatio);
          return <String, dynamic>{};
        }
        if (call.method == 'fieldKeyboard') return null;
        throw StateError(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      addTearDown(tester.view.reset);
      final dimensions = (Platform.environment['GATE0_TEST_VIEW'] ?? '402x874x3').split('x').map(double.parse).toList();
      final phone = Size(dimensions[0], dimensions[1]);
      final ratio = dimensions[2];
      final insets = FakeViewPadding(top: ratio * 62, bottom: ratio * 34);
      tester.view
        ..devicePixelRatio = ratio
        ..physicalSize = phone * ratio
        ..padding = insets
        ..viewPadding = insets;
      await tester.runAsync(() async {
        final loader = FontLoader('packages/swift_host/HostUISans')
          ..addFont(File('../../../flutter/fonts/HostUISans.ttf').readAsBytes().then(ByteData.sublistView));
        await loader.load();
      });
      stressWindowSize = bridge ? null : (size) async {
        // The simulated tablet has a drawing surface without system insets.
        final padding = size == null ? insets : const FakeViewPadding();
        tester.view
          ..physicalSize = (size ?? phone) * ratio
          ..padding = padding
          ..viewPadding = padding;
      };
      final failures = <String>[];
      void check(String label, bool ok, Object details) {
        if (!ok) failures.add('$label $details');
      }
      stressResult = check;
      addTearDown(() {
        stressWindowSize = null;
        stressResult = null;
        gate.close();
      });
      if (links) {
        stressLinkCycles = int.parse(Platform.environment['GATE0_LINK_CYCLES'] ?? '3');
        addTearDown(() => stressLinkCycles = null);
        // Bring the test vsync clock into Swift's monotonic time domain
        // before mounting the first navigation destination.
        await tester.pump(Duration(seconds: gate.native.monotonicTime().ceil() + 1));
      }
      await tester.pumpWidget(const TestView());
      var done = false;
      final result = phoneProbes[bridge ? 'stress-rotation' : key]!().whenComplete(() => done = true);
      final metrics = StressMetrics(gate.host);
      if (links) {
        stressFramePictures = () => metrics.framePictures;
        addTearDown(() => stressFramePictures = null);
      }
      final frameLimit = links ? (stressLinkCycles! + 4) * 280 : 9000;
      for (var i = 0; !done && i < frameLimit; i++) {
        while (taps.isNotEmpty) {
          await tester.tapAt(taps.removeAt(0));
        }
        // Let real codecs and Swift's monotonic animation clock advance.
        if (!links) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(Duration(milliseconds: links ? 48 : 16));
        if (gate.shown.value != null) metrics.sample();
      }
      expect(done, isTrue, reason: 'No DONE from $key');
      await result;
      metrics.finish((label, ok, details) {
        gate.log('GATE $key $label ${ok ? "PASS" : "FAIL"} $details');
        check(label, ok, details);
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(failures, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android),
        skip: Platform.environment['GATE0_LIBRARY'] == null, timeout: Timeout(Duration(minutes: links ? 30 : 4)));
  }
}
