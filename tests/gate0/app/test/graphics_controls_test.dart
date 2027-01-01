import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart';
import 'package:swift_host/swift_host.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  void drawFrame() {
    SwiftHostBinding.host?.frame();
    super.drawFrame();
    SwiftHostBinding.host?.frameSubmitted();
  }
}

void main() {
  _Binding();
  testWidgets('button and toolbar backdrops follow rotation, color changes and navigation', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    addTearDown(gate.close);
    addTearDown(tester.view.reset);
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    const portrait = Size(400, 810), landscape = Size(810, 400), ratio = 2.0;
    const insets = FakeViewPadding(top: 60, bottom: 48);
    tester.view
      ..devicePixelRatio = ratio
      ..physicalSize = portrait * ratio
      ..viewPadding = insets
      ..padding = insets;
    await tester.pump(Duration(seconds: gate.native.monotonicTime().ceil() + 1));
    const key = ValueKey('page');
    Widget page({bool live = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: ColoredBox(
          color: Color(platform.platformBrightness == Brightness.dark ? 0xff000000 : 0xffffffff),
          child: ValueListenableBuilder(
            valueListenable: gate.shown,
            builder: (_, host, _) => host == null
                ? const SizedBox.shrink()
                : SwiftView(host, background: live ? null : const Color(0xffffffff)),
          ),
        ),
      ),
    );
    Future<void> advance(int frames) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
    }
    await tester.pumpWidget(page());
    final profile = SceneProfile();
    final open = gate.show(TestScene.memoryCombined, profile: profile);
    await advance(10);
    final host = await open;
    final nodes = host.scene.nodes.values;
    Rect bounds(SceneNode n) => MatrixUtils.transformRect(n.toScene, Offset.zero & n.frame.size);
    List<Rect> controls() => nodes.where((n) => n.glass != null).map(bounds).toList()..sort((a, b) => a.left.compareTo(b.left));
    Color? iconColor() => nodes.singleWhere((n) =>
        n.symbol != null && n.parent?.kind == NodeKind.button && controls().first.contains(bounds(n).center)).symbol!.color;

    Future<Uint8List> pixels() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      return (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: ratio);
        try {
          return Uint8List.sublistView((await image.toByteData(format: ui.ImageByteFormat.rawRgba))!);
        } finally {
          image.dispose();
        }
      }))!;
    }

    Future<void> compare() async {
      final areas = controls();
      expect(areas, hasLength(3));
      expect(profile.controlBlurs, 3);
      expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
      final actual = await pixels();
      await tester.pumpWidget(page(live: true));
      expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(3));
      final reference = await pixels();
      final width = tester.view.physicalSize.width.toInt();
      for (final rect in areas) {
        var sum = 0, count = 0;
        for (var y = (rect.top * ratio).round(); y < (rect.bottom * ratio).round(); y++) {
          for (var x = (rect.left * ratio).round(); x < (rect.right * ratio).round(); x++) {
            final index = 4 * (y * width + x);
            for (var channel = index; channel < index + 3; channel++) {
              sum += (actual[channel] - reference[channel]).abs();
              count++;
            }
          }
        }
        // Mean absolute error per RGB channel, on a scale of 0 to 255.
        expect(sum / count, lessThan(2), reason: '$rect in ${tester.view.physicalSize}');
      }
      await tester.pumpWidget(page());
    }

    await compare();
    host.scene.scrolls.single.jumpVertically!(400.25);
    await advance(4);
    final initial = iconColor();
    await tester.tapAt(controls().first.center);
    await advance(40);
    expect(iconColor(), isNot(initial));
    await compare();
    platform.platformBrightnessTestValue = Brightness.dark;
    tester.view.physicalSize = landscape * ratio;
    await tester.pumpWidget(page());
    await advance(40);
    expect(nodes.where((n) => n.glass != null).every((n) => n.glass!.dark), isTrue);
    expect(controls().last.right, greaterThan(portrait.width));
    await compare();
    await tester.tapAt(bounds(gate.textNode('Browse')).center);
    await advance(65);
    expect(gate.shows('More cards'), isTrue);
    expect(host.handleBack(), isTrue);
    await advance(65);
    expect(gate.shows('More cards'), isFalse);
    expect(gate.shows('Browse'), isTrue);
    expect(host.scene.scrolls.single.scrollOffset.dy, closeTo(400.25, .01));
    await compare();
    tester.view.physicalSize = portrait * ratio;
    await advance(40);
    await compare();
    expect(host.scene.reports, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: Platform.environment['GATE0_LIBRARY'] == null);
}
