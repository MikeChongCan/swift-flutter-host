import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart' show TestScene;
import 'package:gate0/outline_probe.dart';
import 'package:swift_host/swift_host.dart';

void main() {
  final path = Platform.environment['GATE0_LIBRARY'];
  testWidgets('outline rows share selection and keep child actions separate', (
    tester,
  ) async {
    SwiftHostBinding.acceptTestBinding();
    final library = DynamicLibrary.open(path!);
    final native = NativeLibrary(library);
    expect(native.checkThreads(), 3);
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final host = SwiftHost.attach(native, scene: TestScene.outline.index);
    addTearDown(host.close);
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(1206, 2622);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)),
    );
    Future<void> draw() async {
      host.frame();
      await tester.pump();
    }

    await draw();
    await draw();
    Iterable<SemanticsNode> visit(SemanticsNode node) sync* {
      yield node;
      for (final child in node.debugListChildrenInOrder(
        DebugSemanticsDumpOrder.traversalOrder,
      )) {
        yield* visit(child);
      }
    }

    Set<String> selectedLabels() => {
      for (final node in visit(tester.getSemantics(find.byType(SwiftView))))
        if (node.getSemanticsData().flagsCollection.isSelected ==
            Tristate.isTrue)
          node.label,
    };

    await checkOutline(
      host,
      tap: (point, animated) async {
        await tester.tapAt(point);
        await draw();
        // Advance both the frame timestamp and the linked graph through
        // the 200 ms disclosure animation.
        if (animated) {
          for (var i = 0; i < 16; i++) {
            tester.binding.scheduleFrame();
            await tester.pump(const Duration(milliseconds: 16));
            host.frame();
          }
        }
        await draw();
      },
      check: (name, ok, details) {
        expect(ok, isTrue, reason: '$name $details');
        if (name == 'multiple') expect(selectedLabels(), {'Books', 'Poetry'});
        if (name == 'button')
          expect(selectedLabels(), {'Books', 'Verse', 'Save'});
        if (name == 'normal') expect(selectedLabels(), isEmpty);
      },
    );
    semantics.dispose();
  }, skip: path == null);
}
