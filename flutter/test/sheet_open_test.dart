import 'dart:io';

import 'package:flutter/rendering.dart' show debugOnProfilePaint;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';

// Replay the exact command stream produced by sheetOpeningFrames. Set
// --dart-define=SHEET_TRACE=... to the directory exported by that test.
void main() {
  const trace = String.fromEnvironment('SHEET_TRACE');
  setUp(SwiftHostBinding.acceptTestBinding);

  if (trace.isEmpty) return;
  for (final kind in ['full', 'half']) {
    testWidgets('replay $kind editor twice', (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(1206, 2622);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final directory = '$trace/$kind';
      final stream = List.generate(109, (i) => File('$directory/${i.toString().padLeft(3, '0')}.bin').readAsBytesSync());
      final library = FakeLibrary(stream.first);
      final host = SwiftHost.attach(library, images: ImageCatalog.empty);
      addTearDown(host.close);
      await tester.pumpWidget(SwiftView(host));
      await tester.pump();
      final previousBuild = debugOnRebuildDirtyWidget;
      final previousPaint = debugOnProfilePaint;
      var builds = 0, paints = 0, fieldBuilds = 0;
      // Flutter only tracks builtOnce when debugPrintRebuildDirtyWidgets
      // is enabled. Count rebuilds of the preceding frame's elements.
      var old = <Element>{};
      debugOnRebuildDirtyWidget = (element, _) {
        if (old.contains(element)) {
          builds++;
          if (element.widget is SwiftTextField) fieldBuilds++;
        }
      };
      debugOnProfilePaint = (_) => paints++;
      addTearDown(() {
        debugOnRebuildDirtyWidget = previousBuild;
        debugOnProfilePaint = previousPaint;
      });
      final violations = <String>[];
      final editing = <int>[];
      var lastY = 0.0;
      final rows = StringBuffer('frame,rebuilds,created,repaints,layers,y\n');
      for (var i = 1; i < stream.length; i++) {
        old = tester.allElements.toSet();
        builds = paints = fieldBuilds = 0;
        if (stream[i].isNotEmpty) library.batch(stream[i]);
        host.frame();
        await tester.pump(const Duration(microseconds: 16667));
        final created = tester.allElements.where((e) => !old.contains(e)).length;
        final fields = host.scene.fields;
        final y = fields.isEmpty ? '' : fields.first.toScene.storage[13].toStringAsFixed(2);
        if (i == 36) {
          editing.addAll(fields.map((field) => field.id));
          expect(editing.length, 2);
          lastY = fields.first.toScene.storage[13];
        }
        if (i >= 37 && i <= 67) {
          expect(fields.map((field) => field.id), orderedEquals(editing));
          final currentY = fields.first.toScene.storage[13];
          if (i > 37) expect(currentY, greaterThan(lastY));
          lastY = currentY;
        }
        if (i == 72) expect(fields, isEmpty);
        if ((i >= 2 && i <= 32) || (i >= 39 && i <= 67) || (i >= 74 && i <= 104)) {
          // Framework callbacks can still settle after the initial mount.
          // Rebuilding the editor or recording the page again is a regression.
          if (created != 0 || fieldBuilds != 0 || builds >= 20 || paints >= 20) {
            violations.add('frame $i: $created created, $fieldBuilds field builds, $builds rebuilds, $paints paints');
          }
        }
        rows.writeln('$i,$builds,$created,$paints,${tester.layers.length},$y');
      }
      File('$directory/flutter.csv').writeAsStringSync(rows.toString());
      expect(violations, isEmpty);
    });
  }
}
