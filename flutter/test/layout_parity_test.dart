import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart' show WireFont;
import 'package:swift_host/swift_host.dart';

const _marker = 'gate5.';

Map<String, Rect> _frames(Scene scene) {
  final frames = <String, Rect>{};
  void visit(SceneNode node) {
    final name = node.accessibility?.identifier;
    if (name != null && name.startsWith(_marker)) {
      final key = name.substring(_marker.length);
      expect(frames.containsKey(key), isFalse, reason: 'duplicate marker $key');
      frames[key] = MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);
    }
    for (final child in node.children) {
      visit(child);
    }
  }
  visit(scene.root);
  return frames;
}

void main() {
  final libraryPath = Platform.environment['GATE5_LIBRARY'];
  testWidgets('Gate 5 matches iOS measured layout', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    addTearDown(tester.view.reset);

    final lib = DynamicLibrary.open(libraryPath!);
    final native = NativeLibrary(lib);
    expect(native.checkThreads(), 3, reason: 'Flutter and Swift must share the OS main thread');
    lib.lookupFunction<Void Function(), void Function()>('gate5_setup')();
    await tester.runAsync(() async {
      final loader = FontLoader(WireFont.systemSansFamily)
        ..addFont(File('fonts/HostUISans.ttf').readAsBytes().then(ByteData.sublistView))
        ..addFont(File('fonts/HostUISans-Italic.ttf').readAsBytes().then(ByteData.sublistView));
      await loader.load();
    });

    final golden = jsonDecode(File('../tests/gate5/ios-layout.json').readAsStringSync()) as Map<String, dynamic>;
    final screens = (golden['screens'] as List).cast<String>();
    final viewports = (golden['viewports'] as List).cast<Map<String, dynamic>>();
    final scale = (golden['scale'] as num).toDouble();
    final measurements = golden['measurements'] as Map<String, dynamic>;
    expect(screens.length, 30);
    expect(screens.toSet().length, screens.length);
    expect(viewports.length, 10);
    expect(measurements.keys.toSet(), viewports.map((viewport) => viewport['name']).toSet());
    tester.view.devicePixelRatio = scale;

    var passed = 0, checked = 0, rectangles = 0;
    var maximum = 0.0;
    final failures = <String>[];
    for (final (scene, screen) in screens.indexed) {
      final host = SwiftHost.attach(native, scene: scene);
      try {
        // Resize a live graph across the entire viewport matrix, including fold, unfold and text scale.
        for (final viewport in viewports) {
          final name = viewport['name'] as String;
          final size = Size((viewport['width'] as num).toDouble(), (viewport['height'] as num).toDouble());
          final direction = viewport['rtl'] == true ? TextDirection.rtl : TextDirection.ltr;
          final textScale = TextScaler.linear(viewport['largeText'] == true ? 33 / 17 : 1);
          tester.view.physicalSize = size * scale;
          await tester.pumpWidget(MediaQuery(
            data: MediaQueryData(size: size, devicePixelRatio: scale, textScaler: textScale),
            child: Directionality(textDirection: direction, child: SwiftView(host)),
          ));
          host.frame();
          await tester.pump();
          host.frame();
          await tester.pump();

          final expected = (measurements[name][screen] as Map).cast<String, List>();
          final actual = _frames(host.scene);
          final before = failures.length;
          final check = '$name/$screen';
          if (actual.length != expected.length || !actual.keys.every(expected.containsKey)) {
            failures.add('$check marker mismatch: iOS ${expected.keys.toList()} Flutter ${actual.keys.toList()}');
          }
          if (host.scene.reports.isNotEmpty) failures.add('$check unsupported: ${host.scene.reports.join(', ')}');
          for (final entry in expected.entries) {
            final frame = actual[entry.key];
            if (frame == null) continue;
            rectangles++;
            final reference = entry.value.cast<num>();
            final values = [frame.left, frame.top, frame.width, frame.height];
            final delta = List.generate(4, (index) => (values[index] - reference[index]).abs()).reduce(math.max);
            maximum = math.max(maximum, delta);
            if (delta > 2 || !delta.isFinite) {
              failures.add('$check/${entry.key}: ${delta.toStringAsFixed(3)} pt; iOS $reference Flutter $values');
            }
          }
          checked++;
          if (failures.length == before) passed++;
        }
        final stats = native.sessionStats();
        expect(stats.failedMeasures + stats.measuresOutsideCall, 0, reason: screen);
        if (const {'byline', 'article', 'receipt', 'largeControls'}.contains(screen)) {
          expect(stats.measures, greaterThan(0), reason: '$screen must use the Flutter text measurer');
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        host.close();
      }
    }
    for (final failure in failures) {
      print('GATE 5 layout FAIL $failure');
    }
    print('GATE 5 layout ${failures.isEmpty ? 'PASS' : 'FAIL'} ${screens.length} screens, ${viewports.length} viewports, '
        '$rectangles rectangles, max ${maximum.toStringAsFixed(3)} pt');
    print('GATE 5 DONE $passed/$checked');
    expect(failures, isEmpty);
  }, skip: libraryPath == null, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
