import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;
  const touch = Offset(120, 140);
  const hold = Duration(milliseconds: 500);
  List<String> events() => library.events.where((event) => event.startsWith('gesture') || event.startsWith('primary')).toList();

  testWidgets('local drag lifts once and sends hover, cancellation and one drop in local coordinates', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 1)
      ..u8(1)
      ..node(2, 2, [100, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 2)
      ..u8(2)
      ..children(0, [1, 2]);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    for (final cancel in [true, false]) {
      final finger = await tester.startGesture(const Offset(20, 20));
      await tester.pump(hold);
      await finger.moveTo(const Offset(115, 28));
      if (cancel) {
        await finger.cancel();
      } else {
        await finger.up();
      }
    }
    expect(library.events.where((e) => e.startsWith('drag ')), [
      'drag 0 1 20.0 20.0 1-1', 'drag 7 1 115.0 28.0 1-1',
      'drag 9 2 0.0 0.0 1-1', 'drag 1 2 15.0 28.0 1-1', 'drag 3 0 0.0 0.0 1-1',
      'drag 0 1 20.0 20.0 1-2', 'drag 7 1 115.0 28.0 1-2',
      'drag 9 2 0.0 0.0 1-2', 'drag 1 2 15.0 28.0 1-2',
      'drag 9 2 0.0 0.0 1-2', 'drag 2 2 15.0 28.0 1-2',
    ]);
    expect(host.scene.localDrag.value, isNull);
  });

  testWidgets('local drag reports destination coordinates only on release', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 1)
      ..u8(1)
      ..node(2, 2, [100, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 2)
      ..u8(2)
      ..children(0, [1, 2]);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    for (final cancel in [true, false]) {
      final finger = await tester.startGesture(const Offset(20, 20));
      await tester.pump(hold);
      await finger.moveTo(const Offset(115, 28));
      expect(library.events.where((e) => e.startsWith('drag 2 ')), isEmpty);
      if (cancel) {
        await finger.cancel();
      } else {
        // A frame may move the target after hover. Release uses the new bounds.
        library.batch((Writer()..op(3, 2)..f32s([105, 10, 80, 80])).batch());
        host.frame();
        await finger.up();
      }
    }
    expect(library.events.where((e) => e.startsWith('drag 2 ')), ['drag 2 2 10.0 18.0 1-2']);
    expect(library.events.where((e) => e.startsWith('drag 0 1 ')), hasLength(2));
    expect(library.events.where((e) => e.startsWith('drag 3 ')), ['drag 3 0 0.0 0.0 1-1']);
    expect(host.scene.localDrag.value, isNull);
  });

  testWidgets('the Android drag waits for a slow hold and cannot lift after an early swipe', (tester) async {
    final writer = Writer();
    writer
      ..node(2, 10, [0, 0, 200, 180], () => writer.scroll([200, 900]))
      ..node(1, 4, [0, 0, 80, 80], () => writer.u8(3))
      ..op(0xa2, 1)
      ..u8(1)
      ..children(2, [1])
      ..children(0, [2]);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    expect(await host.transfers.receive(const MethodCall('longPressTimeout', 1000)), isTrue);

    await tester.tapAt(const Offset(20, 20));
    expect(events(), ['primary 1']);

    final finger = await tester.startGesture(const Offset(20, 20));
    await tester.pump(hold);
    expect(host.scene.localDrag.value, isNull);
    await tester.pump(hold);
    expect(host.scene.localDrag.value, isNotNull);
    await finger.cancel();
    expect(host.scene.localDrag.value, isNull);

    final swipe = await tester.startGesture(const Offset(20, 70));
    await swipe.moveBy(const Offset(0, -24), timeStamp: const Duration(milliseconds: 500));
    await swipe.moveBy(const Offset(0, -24), timeStamp: const Duration(milliseconds: 1050));
    expect(host.scene.nodes[2]!.scrollOffset.dy, greaterThan(0));
    await swipe.up(timeStamp: const Duration(milliseconds: 1100));
    expect(host.scene.localDrag.value, isNull);
    expect(events(), ['primary 1']);
    expect(library.events.where((e) => e.startsWith('drag ')), [
      'drag 0 1 20.0 20.0 1-1', 'drag 3 0 0.0 0.0 1-1',
    ]);
  });

  testWidgets('an accepted drag highlights an accepted destination and spring loads once per visit', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 1)
      ..u8(1)
      ..node(2, 2, [100, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 2)
      ..u8(2)
      ..node(3, 4, [200, 0, 80, 80], () => writer.u8(3))
      ..children(0, [1, 2, 3]);
    library = FakeLibrary(writer.batch())..acceptsDrag = false;
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));

    var finger = await tester.startGesture(const Offset(20, 20));
    await tester.pump(hold);
    await finger.moveTo(const Offset(120, 20));
    expect(host.scene.localDrag.value, isNull);
    await finger.up();
    expect(library.events.where((e) => e.startsWith('drag 2 ')), isEmpty);

    library.acceptsDrag = true;
    library.refusedDragTargets.add(2);
    finger = await tester.startGesture(const Offset(20, 20));
    await tester.pump(hold);
    await finger.moveTo(const Offset(120, 20));
    expect(host.scene.localDrag.value!.$2, isNull);
    library.refusedDragTargets.remove(2);
    await finger.moveTo(const Offset(125, 20));
    expect(host.scene.localDrag.value!.$2?.id, 2);

    await finger.moveTo(const Offset(220, 20));
    await tester.pump(const Duration(milliseconds: 600));
    expect(library.events.where((e) => e.startsWith('drag 10 ')), isEmpty);
    await tester.pump(const Duration(milliseconds: 60));
    await finger.moveTo(const Offset(225, 20));
    await tester.pump(const Duration(milliseconds: 750));
    expect(library.events.where((e) => e.startsWith('drag 10 ')), ['drag 10 3 0.0 0.0 1-2']);
    await finger.cancel();
    expect(host.scene.localDrag.value, isNull);
  });

  testWidgets('external drag converts pixels, highlights accepted targets and ignores late callbacks', (tester) async {
    final writer = Writer();
    writer
      ..node(2, 2, [100, 0, 80, 80], () => writer.u32(red))
      ..op(0xa2, 2)
      ..u8(2)
      ..children(0, [2]);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.scene.pixelRatio = 2;
    host.transfers.origin = const Offset(10, 30);
    final args = {
      'token': 'outside', 'x': 250.0, 'y': 116.0,
      'items': [{'mime': 'text/plain', 'text': 'one'}, {'mime': 'text/plain', 'text': 'two'}],
    };
    Future<bool> event(String method) => host.transfers.receive(MethodCall(method, args));
    expect(await event('start'), isTrue);
    library.acceptsDrag = false;
    expect(await event('hover'), isFalse);
    expect(host.scene.localDrag.value?.$2, isNull);
    library.acceptsDrag = true;
    expect(await event('hover'), isTrue);
    expect(host.scene.localDrag.value?.$2?.id, 2);
    expect(await event('leave'), isTrue);
    expect(host.scene.localDrag.value, isNull);
    expect(await event('hover'), isTrue);
    expect(await event('drop'), isTrue);
    expect(await event('end'), isFalse);
    expect(await event('drop'), isFalse);
    expect(library.events.where((e) => e.startsWith('drag 6 2 15.0 28.0 ')), hasLength(1));
    expect(host.scene.localDrag.value, isNull);
  });

  testWidgets('a nested target that declines this type leaves its parent reachable', (tester) async {
    final writer = Writer();
    writer
      ..node(2, 0, [20, 20, 70, 70], () {})
      ..op(0xa2, 2)
      ..u8(2)
      ..node(3, 2, [0, 0, 60, 60], () => writer.u32(red))
      ..op(0xa2, 3)
      ..u8(2)
      ..children(2, [3])
      ..children(0, [2]);
    library = FakeLibrary(writer.batch())..refusedDragTargets.add(3);
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.scene.pixelRatio = 1;
    final args = {'token': 'a', 'x': 50, 'y': 24, 'items': [{'mime': 'text/plain'}]};
    Future<bool> event(String method) => host.transfers.receive(MethodCall(method, args));
    expect(await event('start'), isTrue);
    expect(await event('hover'), isTrue);
    expect(host.scene.localDrag.value?.$2?.id, 2);
    expect(await event('pending'), isTrue);
    library.refusedDragTargets.clear();
    expect(await event('drop'), isFalse, reason: 'a different view took over during the file copy');
    expect(library.events.where((e) => e.startsWith('drag 6 ')), isEmpty);
  });

  test('custom preview stays out of the scene and is painted in the Android shadow', () async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 20, 20], () => writer.u32(red))
      ..op(0xa2, 1)
      ..u8(1)
      ..node(2, 2, [30, 0, 40, 30], () => writer.u32(blue))
      ..op(0xa2, 2)
      ..u8(4)
      ..children(0, [1, 2]);
    final scene = Scene()..apply(writer.batch());
    addTearDown(scene.dispose);
    final pixel = await pixels(scene);
    expect(pixel(12, 10), red);
    expect(pixel(45, 10), clear);
    final png = await scene.dragImage(scene.nodes[1]!);
    final decoder = await ui.instantiateImageCodec(png!);
    final image = (await decoder.getNextFrame()).image;
    expect(image.width, 40);
    expect(image.height, 30);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    expect(data!.getUint8(2), 255);
    expect(data.getUint8(0), 0);
    image.dispose();
    decoder.dispose();
  });

  void disable(Writer writer, int id) {
    writer
      ..op(8, id)
      ..u8(2)
      ..i32(0)
      ..i32(0)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0);
  }

  Future<void> show(
    WidgetTester tester,
    int flags, {
    bool scroll = true,
    bool button = true,
    bool disabled = false,
    bool handle = false,
    bool slider = false,
    double sliderLeft = 60,
    EdgeInsets edges = EdgeInsets.zero,
    TextDirection direction = TextDirection.ltr,
    double inset = 0,
  }) async {
    final writer = Writer();
    if (scroll) {
      writer
        ..node(1, 10, [0, 100, 300, 200], () => writer.scroll([300, 900]))
        ..children(0, [1]);
    }
    writer
      ..node(2, 13, [0, scroll ? 0 : 100, 300, 80], () {
        writer.u8(flags);
        if (flags & 2 != 0) writer.f32s([40, 200]);
      })
      ..node(3, button ? 4 : 2, [flags & 8 == 0 ? 0 : -60, 0, 300, 80], () {
        if (button) {
          writer.u8(3);
        } else {
          writer.u32(red);
        }
      })
      ..children(scroll ? 1 : 0, [2]);
    if (flags & 8 != 0) writer.node(4, 4, [200, 0, 100, 80], () => writer.u8(3));
    if (handle) {
      writer
        ..node(5, 13, [250, 0, 50, 80], () {
          writer.u8(18);
          writer.f32s([40, 200]);
        })
        ..children(3, [5]);
    }
    if (slider) {
      writer
        ..node(6, 13, [sliderLeft, 18, 200, 44], () => writer.u8(64))
        ..node(7, 4, [0, 0, 100, 44], () => writer.u8(1))
        ..node(8, 4, [100, 0, 100, 44], () => writer.u8(1))
        ..children(3, [6])
        ..children(6, [7, 8]);
    }
    writer.children(2, [if (flags & 8 != 0) 4, 3]);
    if (disabled) disable(writer, 2);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(MediaQuery(
      data: MediaQueryData(size: const Size(800, 600), systemGestureInsets: edges),
      child: Directionality(
        textDirection: direction,
        child: Padding(padding: EdgeInsets.only(left: inset), child: SwiftView(host)),
      ),
    ));
  }

  testWidgets('the slider takes a horizontal drag inside a swipeable row and keeps local coordinates', (tester) async {
    await show(tester, 39, slider: true, direction: TextDirection.rtl, inset: 10);
    final finger = await tester.startGesture(touch + const Offset(10, 0));
    await tester.pump(hold);
    await finger.moveBy(const Offset(-40, 2));
    await finger.moveBy(const Offset(-60, 40));
    await finger.up();
    expect(events(), [
      'gesture 6 -10.0 60.0 22.0',
      'gesture 6 -11.0 20.0 24.0',
      'gesture 6 -11.0 -40.0 64.0',
      'gesture 6 -12.0 -40.0 64.0',
    ]);
    expect(host.scene.nodes[1]!.scrollOffset, Offset.zero);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.tapAt(touch + const Offset(10, 0));
    expect(events().last, 'primary 7');
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a vertical drag on the slider scrolls even if it subsequently turns', (tester) async {
    await show(tester, 39, slider: true);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(4, -35));
    await finger.moveBy(const Offset(70, -35));
    await tester.pump(hold);
    expect(host.scene.nodes[1]!.scrollOffset.dy, greaterThan(0));
    await finger.up();
    expect(events(), isEmpty);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('slider cancellation ends once and leaves the next touch free', (tester) async {
    await show(tester, 0, slider: true, scroll: false);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(40, 0));
    await finger.cancel();
    await tester.tapAt(touch + const Offset(60, 0));
    expect(events(), [
      'gesture 6 -10.0 60.0 22.0',
      'gesture 6 -11.0 100.0 22.0',
      'gesture 6 -13.0 100.0 22.0',
      'primary 8',
    ]);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a singular slider transform sends a finite cancellation once', (tester) async {
    await show(tester, 0, slider: true, scroll: false);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(40, 0));
    host.scene.nodes[6]!.scaleX = 0;
    await finger.moveBy(const Offset(20, 0));
    await finger.up();
    expect(events().where((e) => e.startsWith('gesture 6 -13')), ['gesture 6 -13.0 0.0 0.0']);
  });

  testWidgets('disabling a slider before release cancels its active drag once', (tester) async {
    await show(tester, 0, slider: true, scroll: false);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(40, 0));
    final writer = Writer();
    disable(writer, 6);
    library.batch(writer.batch());
    host.frame();
    await finger.up();
    expect(events(), [
      'gesture 6 -10.0 60.0 22.0',
      'gesture 6 -11.0 100.0 22.0',
      'gesture 6 -13.0 100.0 22.0',
    ]);
  });

  testWidgets('hiding a row cancels its swipe on the next move without committing on release', (tester) async {
    await show(tester, 32);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(-30, 0));
    library.batch((Writer()..op(6, 2)..f32s([0, 1, 1, 0.5, 0.5, 0, 0, 0])).batch());
    host.frame();
    await finger.moveBy(const Offset(-20, 0));
    await finger.up();
    expect(events(), ['gesture 2 -1.0 -30.0 0.0', 'gesture 2 -2.0 -30.0 0.0', 'gesture 2 -7.0 -50.0 0.0']);
  });

  testWidgets('an untouchable ancestor cancels an active reorder on release', (tester) async {
    await show(tester, 6, handle: true);
    final finger = await tester.startGesture(const Offset(270, 140));
    library.batch((Writer()..op(2, 1)..u8(11)).batch());
    host.frame();
    await finger.up();
    expect(events(), ['gesture 5 -4.0 0.0 0.0', 'gesture 5 -7.0 0.0 0.0']);
  });

  testWidgets('horizontal drag sends total translation, ends once and cancels the button tap', (tester) async {
    await show(tester, 32);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(-30, 3));
    await finger.moveBy(const Offset(-40, 2));
    await finger.up();
    expect(events(), ['gesture 2 -1.0 -30.0 3.0', 'gesture 2 -2.0 -30.0 3.0', 'gesture 2 -2.0 -70.0 5.0', 'gesture 2 -3.0 -70.0 5.0']);
    expect(host.scene.nodes[1]!.scrollOffset, Offset.zero);
    await tester.tapAt(touch);
    expect(events().last, 'primary 3');
  });

  testWidgets('a Windows mouse reorders on a vertical drag without a hold and leaves horizontal swipes alone', (tester) async {
    await show(tester, 34);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: touch);
    await mouse.down(touch);
    await mouse.moveBy(const Offset(0, 65));
    await mouse.up();
    expect(events(), ['gesture 2 -4.0 0.0 65.0', 'gesture 2 -5.0 0.0 65.0', 'gesture 2 -6.0 0.0 65.0']);
    expect(host.scene.nodes[1]!.scrollOffset, Offset.zero);
    library.events.clear();
    await mouse.down(touch);
    await mouse.moveBy(const Offset(-60, 0));
    await mouse.up();
    expect(events(), ['gesture 2 -1.0 -60.0 0.0', 'gesture 2 -2.0 -60.0 0.0', 'gesture 2 -3.0 -60.0 0.0']);
    await mouse.removePointer();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('an Android mouse cannot start reordering with an immediate vertical drag', (tester) async {
    await show(tester, 34);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: touch);
    await mouse.down(touch);
    await mouse.moveBy(const Offset(0, 65));
    await mouse.up();
    await mouse.removePointer();
    expect(events(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('touch waits for a long press before reordering a movable row', (tester) async {
    await show(tester, 34);
    final finger = await tester.startGesture(touch);
    await tester.pump(hold - const Duration(milliseconds: 1));
    expect(events(), isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await finger.moveBy(const Offset(0, 65));
    await finger.up();
    expect(events(), ['gesture 2 -4.0 0.0 0.0', 'gesture 2 -5.0 0.0 65.0', 'gesture 2 -6.0 0.0 65.0']);
    expect(host.scene.nodes[1]!.scrollOffset, Offset.zero);
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('a vertical drag, even with a later sideways turn, only scrolls', (tester) async {
    await show(tester, 39);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(8, -35));
    await finger.moveBy(const Offset(80, -35));
    await tester.pump(hold);
    expect(host.scene.nodes[1]!.scrollOffset.dy, greaterThan(0));
    await finger.up();
    expect(events(), isEmpty);
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('RTL uses physical direction and a cancelled swipe cannot commit', (tester) async {
    await show(tester, 1, direction: TextDirection.rtl);
    await tester.dragFrom(touch, const Offset(-60, 0));
    expect(events(), isEmpty);
    final finger = await tester.startGesture(touch);
    await finger.moveBy(const Offset(90, 0));
    await finger.cancel();
    expect(events(), ['gesture 2 -1.0 90.0 0.0', 'gesture 2 -2.0 90.0 0.0', 'gesture 2 -7.0 90.0 0.0']);
  });

  testWidgets('the screen edge is reserved even when the view is inset', (tester) async {
    await show(tester, 1, edges: const EdgeInsets.only(left: 32), inset: 10);
    await tester.dragFrom(const Offset(30, 140), const Offset(70, 0));
    expect(events(), isEmpty);
    await tester.dragFrom(const Offset(35, 140), const Offset(70, 0));
    expect(events().last, 'gesture 2 -3.0 70.0 0.0');
  });

  testWidgets('the fallback leading strip leaves a back swipe free', (tester) async {
    await show(tester, 1);
    await tester.dragFrom(const Offset(10, 140), const Offset(80, 0));
    expect(events(), isEmpty);
  });

  testWidgets('a slider can start at its leading thumb inside a system gesture inset', (tester) async {
    await show(tester, 1, slider: true, sliderLeft: 16, edges: const EdgeInsets.only(left: 32));
    final finger = await tester.startGesture(const Offset(16, 140));
    await finger.moveBy(const Offset(40, 0));
    await finger.up();
    expect(events(), ['gesture 6 -10.0 0.0 22.0', 'gesture 6 -11.0 40.0 22.0', 'gesture 6 -12.0 40.0 22.0']);
  });

  testWidgets('a trailing handle starts inside the right system gesture inset', (tester) async {
    await show(tester, 6, handle: true, inset: 500, edges: const EdgeInsets.only(right: 32));
    final finger = await tester.startGesture(const Offset(790, 140));
    await finger.moveBy(const Offset(0, 30));
    await finger.up();
    expect(events(), ['gesture 5 -4.0 0.0 0.0', 'gesture 5 -5.0 0.0 30.0', 'gesture 5 -6.0 0.0 30.0']);
  });

  testWidgets('a menu opens on hold inside the fallback back strip', (tester) async {
    await show(tester, 5);
    final finger = await tester.startGesture(const Offset(10, 140));
    await tester.pump(hold);
    await finger.up();
    expect(events(), ['gesture 2 -8.0 0.0 0.0']);
  });

  testWidgets('a standalone menu opens once on hold and never on release', (tester) async {
    await show(tester, 4, scroll: false, button: false);
    final finger = await tester.startGesture(touch);
    await tester.pump(hold);
    await finger.moveBy(const Offset(0, 20));
    await finger.up();
    expect(events(), ['gesture 2 -8.0 0.0 0.0']);
  });

  testWidgets('a disabled menu, swipe and reorder leave the button alone', (tester) async {
    await show(tester, 39, disabled: true);
    final finger = await tester.startGesture(touch);
    await tester.pump(hold);
    await finger.up();
    expect(events(), ['primary 3']);
    await tester.dragFrom(touch, const Offset(-60, 0));
    expect(events(), ['primary 3']);
  });

  testWidgets('a removed row cannot receive a pending hold', (tester) async {
    await show(tester, 4);
    final finger = await tester.startGesture(touch);
    library.batch((Writer()..children(1, [])..op(5, 2)).batch());
    host.frame();
    await tester.pump(hold);
    await finger.up();
    expect(events(), isEmpty);
  });

  testWidgets('the handle starts immediately and the body opens its menu on hold', (tester) async {
    await show(tester, 6, handle: true);
    final finger = await tester.startGesture(const Offset(270, 140));
    expect(events(), ['gesture 5 -4.0 0.0 0.0']);
    await finger.cancel();
    final body = await tester.startGesture(touch);
    await tester.pump(hold);
    await body.up();
    expect(events(), ['gesture 5 -4.0 0.0 0.0', 'gesture 5 -7.0 0.0 0.0', 'gesture 2 -8.0 0.0 0.0']);
  });

  testWidgets('a held drag scrolls the list under a stationary finger and stops on drop', (tester) async {
    await show(tester, 2);
    final finger = await tester.startGesture(touch);
    await tester.pump(hold);
    await finger.moveBy(const Offset(0, 150));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    final offset = host.scene.nodes[1]!.scrollOffset.dy;
    expect(offset, greaterThan(0));
    expect(events().first, 'gesture 2 -4.0 0.0 0.0');
    expect(events().last, 'gesture 2 -5.0 0.0 ${150 + offset}');
    await finger.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(host.scene.nodes[1]!.scrollOffset.dy, offset);
    expect(events().last, 'gesture 2 -6.0 0.0 ${150 + offset}');
  });

  testWidgets('an open row behind a sheet cannot take its taps or holds', (tester) async {
    await show(tester, 41);
    final writer = Writer();
    writer
      ..node(10, 0, [0, 0, 300, 300], () {})
      ..op(8, 10)
      ..u8(0)
      ..i32(0)
      ..i32(1 << 14)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0)
      ..node(11, 13, [0, 100, 300, 80], () => writer.u8(4))
      ..node(12, 4, [0, 0, 300, 80], () => writer.u8(1))
      ..children(11, [12])
      ..children(10, [11])
      ..children(0, [1, 10]);
    library.batch(writer.batch());
    host.frame();
    await tester.pump();
    await tester.tapAt(touch);
    await tester.longPressAt(touch);
    expect(events(), ['primary 12', 'gesture 11 -8.0 0.0 0.0']);
  });

  testWidgets('an open row only exposes its uncovered actions and closes on a body or outside tap', (tester) async {
    await show(tester, 41);
    await tester.tapAt(const Offset(270, 140));
    await tester.tapAt(const Offset(220, 140));
    await tester.tapAt(const Offset(350, 140));
    expect(events(), ['primary 4', 'gesture 2 -9.0 0.0 0.0', 'gesture 2 -9.0 0.0 0.0']);
  });

  testWidgets('a trailing action can be swiped shut even without a leading action', (tester) async {
    await show(tester, 40);
    await tester.dragFrom(touch, const Offset(60, 0));
    expect(events().first, startsWith('gesture 2 -1.0'));
    expect(events().last, 'gesture 2 -3.0 60.0 0.0');
  });
}
