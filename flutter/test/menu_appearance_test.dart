import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';

const _key = ValueKey('scene');
const _size = Size(402, 874);

/// Batches of a real menu, written by MenuAppearanceTests.swift with MENU_TRACE=flutter/test/fixtures.
Iterable<Uint8List> _batches(String name) sync* {
  final bytes = File('test/fixtures/menu_$name.bin').readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  for (var start = 0; start < bytes.length;) {
    final length = data.getUint32(start + 16, Endian.little);
    if (length < 24) throw const FormatException('Invalid batch length');
    yield Uint8List.sublistView(bytes, start, start + length);
    start += length;
  }
}

Iterable<SemanticsNode> _nodes(SemanticsNode node) sync* {
  yield node;
  for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
    yield* _nodes(child);
  }
}

class _Picture {
  _Picture(this.rgba);
  final Uint8List rgba;
  (int, int, int) at(double x, double y) {
    final i = 4 * (y.round() * _size.width.toInt() + x.round());
    return (rgba[i], rgba[i + 1], rgba[i + 2]);
  }

  double light(double x, double y) {
    final (r, g, b) = at(x, y);
    return (r + g + b) / 3;
  }
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;

  Future<_Picture> show(WidgetTester tester, String name) async {
    for (final (family, file) in const [
      ('packages/swift_host/HostUISans', 'fonts/HostUISans.ttf'),
      ('packages/swift_host/MaterialSymbolsOutlined', 'fonts/MaterialSymbolsOutlined.ttf'),
    ]) {
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())))).load();
    }
    tester.view..devicePixelRatio = 1..physicalSize = _size;
    addTearDown(tester.view.reset);
    final batches = _batches(name).toList();
    library = FakeLibrary(batches.first);
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: RepaintBoundary(
      key: _key,
      child: ColoredBox(color: const Color(0xffffffff), child: SwiftView(host)),
    )));
    for (final batch in batches.skip(1)) {
      library.batch(batch);
      host.frame();
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 16));
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_key));
    return (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (Platform.environment['MENU_PICTURES'] case final directory?) {
        final large = await boundary.toImage(pixelRatio: 2);
        final png = await large.toByteData(format: ui.ImageByteFormat.png);
        File('$directory/menu_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        large.dispose();
      }
      image.dispose();
      return _Picture(Uint8List.sublistView(rgba!));
    }))!;
  }

  // The page is a gradient from orange to blue. The menu hangs from y = 60, centered, 250 wide.
  const left = (_w - 250) / 2, right = left + 250;

  testWidgets('a menu shows the page through its material, lighter or darker than it', (tester) async {
    final light = await show(tester, 'light');
    // A gap between rows at the right, where no text is.
    final (r1, _, b1) = light.at(left + 20, 100);
    final (r2, _, b2) = light.at(right - 16, 100);
    expect(r1, greaterThan(r2));
    expect(b2, greaterThan(b1));
    expect(light.light(right - 16, 100), greaterThan(light.light(right + 60, 100) + 40));
    final dark = await show(tester, 'dark');
    expect(dark.light(right - 16, 100), lessThan(light.light(right - 16, 100) - 80));
  });

  testWidgets('reduced transparency makes the card opaque', (tester) async {
    for (final name in ['light_reduced', 'dark_reduced']) {
      final picture = await show(tester, name);
      final (r1, g1, b1) = picture.at(left + 20, 100);
      final (r2, g2, b2) = picture.at(right - 16, 100);
      expect([r1 - r2, g1 - g2, b1 - b2].every((d) => d.abs() <= 2), isTrue, reason: '$name $r1 $g1 $b1 $r2 $g2 $b2');
    }
  });

  testWidgets('the corners are round and the shadow stays outside of the card', (tester) async {
    final picture = await show(tester, 'light_reduced');
    final top = _cardTop(picture), middle = top + 150;
    // The page, not the card, in the corner.
    expect(picture.at(left + 3, top + 3).$3, lessThan(200));
    // Darker beside the card than far from it, and no darker just inside of its edge than in the middle.
    expect(picture.light(left - 4, middle), lessThan(picture.light(left - 4, 860) - 3));
    expect((picture.light(left + 4, middle) - picture.light(left + 16, middle)).abs(), lessThan(3));
  });

  testWidgets('one hairline separates groups and the pressed row has a round highlight', (tester) async {
    final plain = await show(tester, 'light_reduced');
    final top = _cardTop(plain);
    double line(double y) => plain.light(left + 40, y);
    // Rows: 3 × 44, then a hairline in the middle of 21.
    final separator = top + 10 + 3 * 44 + 10;
    final drawn = [for (var y = separator - 2; y <= separator + 2; y++) line(y)].reduce((a, b) => a < b ? a : b);
    expect(drawn, lessThan(line(separator - 6) - 8));
    // Nothing between the first two rows.
    for (var y = top + 51; y <= top + 57; y++) {
      expect((plain.light(right - 14, y) - plain.light(right - 14, top + 30)).abs(), lessThan(2));
    }
    final released = await show(tester, 'light'), pressed = await show(tester, 'pressed');
    final row = _cardTop(released) + 10 + 44 + 22;
    expect(pressed.light(right - 30, row), lessThan(released.light(right - 30, row) - 12));
    expect((pressed.light(right - 4, row) - released.light(right - 4, row)).abs(), lessThan(3));
    expect((pressed.light(right - 30, row + 44) - released.light(right - 30, row + 44)).abs(), lessThan(3));
  });

  testWidgets('rows are buttons with their state, and the page behind is not read', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, 'light');
    final nodes = _nodes(tester.getSemantics(find.byType(SwiftView))).where((node) => node.label.isNotEmpty).toList();
    final labels = [for (final node in nodes) node.label];
    expect(labels, containsAllInOrder(['Copy', 'Share', 'Unavailable', 'Show Done', 'Show Tags', 'More', 'Danger', 'Delete', 'Dismiss']));
    expect(labels, isNot(contains('Actions')));
    SemanticsData data(String label) => nodes.firstWhere((node) => node.label == label).getSemanticsData();
    for (final label in ['Copy', 'Share', 'More', 'Delete', 'Show Done']) {
      expect(data(label).hasAction(SemanticsAction.tap), isTrue, reason: label);
    }
    expect(data('Unavailable').hasAction(SemanticsAction.tap), isFalse);
    expect(data('Unavailable').flagsCollection.isEnabled, ui.Tristate.isFalse);
    expect(data('Show Done').flagsCollection.isToggled, ui.Tristate.isTrue);
    expect(data('Show Tags').flagsCollection.isToggled, ui.Tristate.isFalse);
    handle.dispose();
  });

  testWidgets('a tap chooses a row and a tap beside the card closes it', (tester) async {
    final picture = await show(tester, 'light');
    final top = _cardTop(picture);
    await tester.tapAt(Offset(right - 30, top + 31));
    await tester.pump(const Duration(milliseconds: 50));
    final chosen = library.events.length;
    expect(chosen, greaterThan(0));
    await tester.tapAt(const Offset(20, 800));
    await tester.pump(const Duration(milliseconds: 50));
    expect(library.events.length, greaterThan(chosen));
  });

  for (final name in ['submenu', 'context', 'popover', 'dark_reduced']) {
    testWidgets('$name draws without an unsupported report', (tester) async {
      final picture = await show(tester, name);
      expect(picture.rgba.any((value) => value != 255), isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}

const _w = 402.0;

/// The first row below the top of the page where the opaque or light card begins at its middle.
double _cardTop(_Picture picture) {
  for (var y = 40.0; y < 200; y++) {
    if (picture.light(_w / 2 + 90, y) > picture.light(_w / 2 + 90, 20) + 30) return y;
  }
  return fail('no card');
}
