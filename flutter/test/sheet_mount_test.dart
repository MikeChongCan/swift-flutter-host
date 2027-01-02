import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary, debugOnProfilePaint;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('the moving sheet samples only the page and reuses it on the first step', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(200, 200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final writer = Writer();
    void move(double y) {
      writer
        ..op(6, 3)
        ..f32s([1, 1, 1, .5, .5, 0, y, 0]);
    }

    writer
      ..node(1, 2, [0, 0, 100, 200], () => writer.u32(red))
      ..node(2, 2, [100, 0, 100, 200], () => writer.u32(blue))
      ..children(0, [1, 2]);
    final library = FakeLibrary(writer.batch(minor: 3));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    final stats = host.scene.profile = SceneProfile();
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: SwiftView(host)));
    await tester.pump();
    writer
      ..node(3, 0x96, [0, 0, 200, 200], () => writer.f32s([100, 12, 12]))
      ..node(4, 2, [90, 10, 20, 20], () => writer.u32(0xff00ff00))
      ..children(3, [4])
      ..children(0, [1, 2, 3]);
    move(200);
    library.batch(writer.batch(minor: 3));
    host.frame();
    await tester.pump();
    final backdrop = host.scene.liveResources().images.single;
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    var parentPaints = 0;
    final previous = debugOnProfilePaint;
    debugOnProfilePaint = (object) {
      if (identical(object, boundary)) parentPaints++;
    };
    addTearDown(() => debugOnProfilePaint = previous);
    move(80);
    library.batch(writer.batch(minor: 3));
    host.frame();
    await tester.pump();
    expect(host.scene.onlySheetMotion, isTrue);
    expect(host.scene.liveResources().images.single, same(backdrop));
    expect(stats.liveBlurs, 0);
    expect(parentPaints, 0);
    debugOnProfilePaint = previous;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
      int channel(int y, int c) => pixels.getUint8(4 * (y * 200 + 100) + c);
      expect(channel(50, 0), 0); // Above the sheet the edge stays sharp.
      expect(channel(100, 1), 255); // The card's own green square stays sharp.
      expect(channel(150, 0), greaterThan(60));
      expect(channel(150, 2), greaterThan(60));
    });

    // A content update must still unregister the old sheet and its image.
    writer
      ..op(2, 3)
      ..u8(0);
    library.batch(writer.batch(minor: 3));
    host.frame();
    await tester.pump();
    expect(host.scene.hasSheets, isFalse);
    expect(host.scene.liveResources().images, isEmpty);
  });
}
