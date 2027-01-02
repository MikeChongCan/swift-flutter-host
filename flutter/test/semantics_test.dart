import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show SpellOutStringAttribute, TextRange, Tristate;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

const _header = 2, _modal = 1 << 14;

extension on Writer {
  void text(int id, List<double> frame, String text) => node(id, 1, frame, () {
    f32(16);
    u16(400);
    u8(0);
    u8(0);
    u8(0);
    u32(red);
    i32(0);
    u8(0);
    f32s([0, 0]);
    string(text);
  });

  void button(int id, List<double> frame, {int flags = 3}) => node(id, 4, frame, () => u8(flags));

  void field(int id, List<double> frame, String text, String placeholder, {bool secure = false, bool enabled = true}) => node(id, 3, frame, () {
    u8(1);
    string(text);
    i32(-1);
    i32(-1);
    string(placeholder);
    f32(16);
    u16(400);
    u8(0);
    u8(0);
    u8(0);
    u32(red);
    u8(enabled ? 1 : 0);
    u8(secure ? 1 : 0);
    u8(0);
    u8(0);
  });

  void symbol(int id, List<double> frame, String name) {
    node(id, 9, frame, () {
      string('star');
      u8(0);
      u16(400);
      f32(16);
      u8(0);
      u32(red);
    });
    op(9, id);
    string(name);
  }

  void picture(int id, List<double> frame, String name) {
    node(id, 2, frame, () => u32(red));
    // The kind of a picture that is missing: it needs no file here.
    op(2, id);
    u8(255);
    string('image');
    op(9, id);
    string(name);
  }

  void says(
    int id, {
    int flags = 0,
    String? label,
    String? value,
    String? hint,
    String? identifier,
    int added = 0,
    int removed = 0,
    int level = 0,
    int children = 0,
    int isOn = 0,
    double priority = 0,
    List<(int, String)> actions = const [],
  }) {
    op(8, id);
    u8(flags);
    for (final text in [label, value, hint, identifier]) {
      u8(text == null ? 0 : 1);
      if (text != null) string(text);
    }
    i32(added);
    i32(removed);
    u8(level);
    u8(children);
    u8(isOn);
    f32(priority);
    i32(actions.length);
    for (final (kind, name) in actions) {
      u8(kind);
      string(name);
    }
  }
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  test('projected fields and rotated scrolls use local reveal distances', () {
    final w = Writer();
    w.node(1, 0x60, [100,10,100,60], () => w.f32s([0,0,2,2,90,0,0]));
    w.node(2, 10, [0,0,100,60], () => w.scroll([100,200]));
    w.node(3, 0x61, [0,70,40,20], () => w.f32s([1,0,0, .5,1,0, 5,0,1]));
    w.field(4, [0,0,40,20], 'text', 'placeholder');
    w..children(0,[1])..children(1,[2])..children(2,[3])..children(3,[4]);
    final scene = Scene()..apply(w.batch(minor:2));
    final field = scene.nodes[4]!, scroll = scene.nodes[2]!;
    double? moved;
    scroll.movers[Axis.vertical] = (offset) => moved = offset;
    field.reveal();
    expect(moved, 30);
    scroll.scrollOffset = const Offset(0, 50);
    expect(scene.fieldAt(field, const Offset(40,70)), isTrue);
    final rect = scene.spokenFields[4]!.rect;
    expect(rect.left, closeTo(20, .001));
    expect(rect.top, closeTo(20, .001));
    expect(rect.size.width, closeTo(40, .001));
    expect(rect.size.height, closeTo(100, .001));
  });
  test('a vanishing edge never reaches semantics or scroll movers', () {
    final w = Writer();
    w
      ..node(1, 10, [0, 0, 100, 60], () => w.scroll([200, 200], flags: 0x3f))
      ..node(2, 0x61, [0, 70, 64, 20], () => w.f32s([1, 0, -1 / 64, 0, 1, 0, 0, 0, 1]))
      ..field(3, [0, 0, 64, 20], 'pole', 'placeholder')
      ..field(4, [0, 0, 20, 20], 'finite', 'placeholder')
      ..field(5, [0, 0, 16, 8], 'inset', 'placeholder')
      ..children(0, [1])
      ..children(1, [2, 4])
      ..children(2, [3, 5]);
    final scene = Scene()..apply(w.batch(minor: 2));
    final offsets = <double>[];
    scene.nodes[1]!.movers
      ..[Axis.horizontal] = offsets.add
      ..[Axis.vertical] = offsets.add;
    scene.nodes[3]!.reveal();
    expect(scene.spokenFields.keys, [5, 4]);
    expect(offsets, isEmpty);
    expect(scene.reports.single, contains('projectionEffect'));
  });

  late FakeLibrary library;
  late SwiftHost host;

  Future<void> show(WidgetTester tester, void Function(Writer writer) write) async {
    final writer = Writer();
    write(writer);
    library = FakeLibrary(writer.batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
  }

  Future<void> change(WidgetTester tester, void Function(Writer writer) write) async {
    final writer = Writer();
    write(writer);
    library.batch(writer.batch());
    host.frame();
    await tester.pump();
  }

  /// What a reader finds in its order, groups in brackets.
  Iterable<SemanticsNode> nodes(SemanticsNode node) sync* {
    yield node;
    for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
      yield* nodes(child);
    }
  }

  SemanticsNode root(WidgetTester tester) => tester.getSemantics(find.byType(SwiftView));
  Iterable<SemanticsNode> fields(WidgetTester tester) =>
      nodes(root(tester)).where((node) => !node.isMergedIntoParent && node.getSemanticsData().flagsCollection.isTextField);
  SemanticsNode find1(WidgetTester tester, String label) => nodes(root(tester)).singleWhere((node) => node.label == label);
  List<String> labels(WidgetTester tester) => [
    for (final node in nodes(root(tester)))
      if (node.label.isNotEmpty) node.label,
  ];
  void perform(SemanticsNode node, SemanticsAction action, [Object? argument]) => node.owner!.performAction(node.id, action, argument);

  // The same incremental payloads as an animated shape, effect or Canvas.
  // Listen after the initial frame. SemanticsOwner notifies its listeners
  // when it submits an update to the engine, even in release builds.
  for (final (name, kind, paint) in <(String, int, void Function(Writer, int))>[
    ('spinner', 5, (w, tick) {
      w.i32(16);
      for (var i = 0; i < 16; i++) {
        final angle = (i * 3 + tick) * math.pi / 30;
        w..u8(i == 0 ? 0 : 1)..f32s([10 + 8 * math.cos(angle), 10 + 8 * math.sin(angle)]);
      }
      w..f32s([20, 20])..color(null)..color(blue)..line(2);
    }),
    ('rotation', 0x60, (w, tick) => w.f32s([0, 0, 1, 1, tick * 12.0, .5, .5])),
    ('opacity pulse', 6, (w, tick) => w.f32(.6 + .4 * math.cos(tick * math.pi / 15))),
    ('TimelineView color', 2, (w, tick) => w.u32(red + tick)),
    ('Canvas', 0x78, (w, tick) {
      w..i32(1)..u8(1)..rectangle(0, 0, 1.0 + tick % 20, 20)..color(blue)..u8(0);
    }),
  ]) {
    for (final named in [false, true]) {
      testWidgets('semantics idle during $name with ${named ? "a named action" : "a plain row"}', (tester) async {
        await show(tester, (w) {
          w
            ..node(1, 0, [0, 0, 160, 44], () {})
            ..says(1, value: 'In progress', children: 3, actions: [if (named) (3, 'Cancel')])
            ..text(2, [32, 12, 100, 20], 'Download')
            ..node(3, kind, [6, 12, 20, 20], () => paint(w, 0))
            ..node(5, 10, [0, 0, 160, 100], () => w.scroll([160, 200]))
            ..children(1, [2, 3])
            ..children(5, [1])
            ..children(0, [5]);
          if (kind == 0x60 || kind == 6) {
            w..node(4, 2, [0, 0, 10, 20], () => w.u32(blue))..children(3, [4]);
          }
        });
        final row = find1(tester, 'Download');
        expect(row.value, 'In progress');
        final annotation = row.attributedLabel;
        final projection = host.scene.spoken;
        var updates = 0;
        void count() => updates++;
        final owner = row.owner!..addListener(count);
        for (var tick = 1; tick <= 60; tick++) {
          await change(tester, (w) {
            w..op(2, 3)..u8(kind);
            paint(w, tick);
          });
        }
        owner.removeListener(count);
        expect(updates, 0);
        expect(host.scene.spoken, same(projection));
        expect(find1(tester, 'Download'), same(row));
        expect(row.attributedLabel, same(annotation), reason: 'a scroll rebuild must not reconfigure each spoken stop');
      });
    }
  }

  testWidgets('reader changes arrive in the same frame, equivalent configurations stay quiet', (tester) async {
    var label = 'Item', value = 'One', identifier = 'first', priority = 0.0, flags = 0;
    var actions = [(3, 'Pin'), (3, 'Share')];
    void describe(Writer w) => w.says(1, label: label, value: value, identifier: identifier, actions: actions, priority: priority, flags: flags);
    await show(tester, (w) {
      w..text(1, [0, 0, 80, 40], 'Item')..text(2, [0, 40, 80, 40], 'Other')..children(0, [1, 2]);
      describe(w);
    });
    final item = find1(tester, label);
    var updates = 0;
    void count() => updates++;
    final owner = item.owner!..addListener(count);
    Future<void> check({bool changed = true}) async {
      updates = 0;
      await change(tester, describe);
      expect(updates, changed ? 1 : 0);
      expect(find1(tester, label), same(item));
      expect(item.value, value);
      expect(item.identifier, identifier);
    }

    await check(changed: false);
    label = 'Result';
    await check();
    value = 'Two';
    await check();
    identifier = 'second';
    await check();
    actions = actions.reversed.toList();
    await check();
    // Flutter sorts the platform IDs numerically. The Swift index changes
    // independently of those IDs when the source order changes.
    perform(item, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Pin')));
    expect(library.events.last, 'accessibilityAction 1 1.0');
    actions = [(3, 'Save')];
    await check();
    expect(CustomSemanticsAction.getAction(item.getSemanticsData().customSemanticsActionIds!.single)!.label, 'Save');
    actions = [];
    await check();
    expect(item.getSemanticsData().hasAction(SemanticsAction.customAction), isFalse);
    priority = -1;
    await check();
    expect(labels(tester), ['Other', 'Result']);
    await check(changed: false);
    flags = 4;
    await check();
    await check(changed: false);
    owner.removeListener(count);
  });

  testWidgets('a combined action keeps its name but calls its new owner', (tester) async {
    await show(tester, (w) => w
      ..node(1, 0, [0, 0, 160, 44], () {})
      ..says(1, children: 3)
      ..text(2, [0, 0, 80, 44], 'Left')
      ..text(3, [80, 0, 80, 44], 'Right')
      ..says(2, actions: [(3, 'Pin')])
      ..children(0, [1])
      ..children(1, [2, 3]));
    final row = find1(tester, 'Left, Right');
    final pin = row.getSemanticsData().customSemanticsActionIds!.single;
    perform(row, SemanticsAction.customAction, pin);
    expect(library.events.last, 'accessibilityAction 2 0.0');
    var updates = 0;
    void count() => updates++;
    final owner = row.owner!..addListener(count);
    await change(tester, (w) => w..says(2)..says(3, actions: [(3, 'Pin')]));
    owner.removeListener(count);
    expect(updates, 0);
    perform(row, SemanticsAction.customAction, pin);
    expect(library.events.last, 'accessibilityAction 3 0.0');
  });

  testWidgets('accessible motion reaches its final bounds and opacity crosses zero both ways', (tester) async {
    await show(tester, (w) => w
      ..node(1, 6, [0, 0, 100, 44], () => w.f32(1))
      ..text(2, [5, 8, 60, 20], 'Moving')
      ..children(0, [1])
      ..children(1, [2]));
    final item = find1(tester, 'Moving');
    var updates = 0;
    void count() => updates++;
    final owner = item.owner!..addListener(count);
    for (var step = 1; step <= 60; step++) {
      await change(tester, (w) => w..op(6, 1)..f32s([.5, 1, 1, .5, .5, step.toDouble(), 0, 0]));
    }
    expect(updates, greaterThan(0));
    expect(find1(tester, 'Moving'), same(item));
    expect(item.rect, const Rect.fromLTWH(65, 8, 60, 20));
    updates = 0;
    await change(tester, (w) => w..op(2, 1)..u8(6)..f32(.5));
    expect(updates, 0);
    await change(tester, (w) => w..op(2, 1)..u8(6)..f32(0));
    expect(updates, 1);
    expect(labels(tester), isEmpty);
    await change(tester, (w) => w..op(2, 1)..u8(6)..f32(1));
    expect(updates, 2);
    expect(find1(tester, 'Moving').rect, item.rect);
    owner.removeListener(count);
  });

  testWidgets('motion brings clipped content back and a decoration can acquire a label', (tester) async {
    await show(tester, (w) => w
      ..node(1, 7, [0, 0, 120, 80], () => w.rectangle(0, 0, 120, 80))
      ..node(2, 0x60, [0, 0, 80, 40], () => w.f32s([0, 0, 1, 1, 0, .5, .5]))
      ..symbol(3, [0, 0, 40, 40], '')
      ..children(0, [1])
      ..children(1, [2])
      ..children(2, [3]));
    final silent = host.scene.spoken;
    Future<void> move(double x, double opacity) => change(tester, (w) => w
      ..op(6, 2)..f32s([opacity, 1, 1, .5, .5, x, 0, 0]));
    await move(140, 1);
    expect(host.scene.spoken, same(silent));
    await change(tester, (w) => w..op(9, 3)..string('Star'));
    expect(labels(tester), isEmpty);
    await move(100, 1);
    expect(find1(tester, 'Star').rect, const Rect.fromLTWH(100, 0, 20, 40));
    await move(30, 0);
    expect(labels(tester), isEmpty);
    await move(20, .5);
    expect(find1(tester, 'Star').rect, const Rect.fromLTWH(20, 0, 40, 40));
    await change(tester, (w) => w..op(3, 2)..f32s([10, 5, 80, 40]));
    expect(find1(tester, 'Star').rect, const Rect.fromLTWH(30, 5, 40, 40));
  });

  testWidgets('a vanishing edge is reported once and never enters the semantics tree', (tester) async {
    await show(tester, (w) => w
      ..node(1, 10, [0, 0, 100, 60], () => w.scroll([100, 200]))
      ..node(2, 0x61, [0, 70, 64, 20], () => w.f32s([1, 0, -1 / 64, 0, 1, 0, 0, 0, 1]))
      ..text(3, [0, 0, 64, 20], 'pole')
      ..text(4, [0, 0, 20, 20], 'finite')
      ..children(0, [1])
      ..children(1, [2, 4])
      ..children(2, [3]));
    await tester.pump();
    expect(labels(tester), contains('finite'));
    expect(labels(tester), isNot(contains('pole')));
    expect(library.logs.where((line) => line.contains('projectionEffect')), hasLength(1));
  });

  testWidgets('custom content and alternate names reach the reader', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 100, 50])
      ..says(1, label: 'Run', hint: 'Go')
      ..op(0x9e, 1)
      ..i32(2)
      ..string('Start')
      ..string('Begin')
      ..i32(2)
      ..string('Count')
      ..string('Three')
      ..u8(1)
      ..string('Note')
      ..string('Quiet')
      ..u8(0)
      ..children(0, [1]));
    final run = find1(tester, 'Run, Count, Three');
    expect(run.hint, 'Go, Note, Quiet, Start, Begin');
    final names = run.getSemanticsData().customSemanticsActionIds!.map((id) => CustomSemanticsAction.getAction(id)!.label);
    expect(names, containsAll(['Start', 'Begin', 'Count, Three', 'Note, Quiet']));
    perform(run, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Start')));
    expect(library.events, contains('primary 1'));
    handle.dispose();
  });

  testWidgets('a disclosure heading uses its sole title identifier across rebuilds', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (w) => w
      ..button(1, [0, 0, 240, 44])
      ..says(1, added: _header, children: 3)
      ..text(2, [8, 12, 80, 20], 'Done 2')
      ..says(2, identifier: 'done-header')
      ..children(1, [2])
      ..children(0, [1]));
    final closed = find1(tester, 'Done 2');
    expect(closed.getSemanticsData().identifier, 'done-header');
    perform(closed, SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    await change(tester, (w) => w
      ..text(3, [8, 12, 80, 20], 'Done 3')
      ..says(3, identifier: 'done-header')
      ..text(4, [8, 54, 80, 20], 'Row')
      ..children(1, [3])
      ..children(0, [1, 4]));
    final open = find1(tester, 'Done 3');
    expect(open.getSemanticsData().identifier, 'done-header');
    expect(labels(tester), ['Done 3', 'Row']);
    await change(tester, (w) => w.says(3, identifier: 'another-title'));
    expect(find1(tester, 'Done 3').getSemanticsData().identifier, 'another-title');
    await change(tester, (w) => w.says(3));
    expect(find1(tester, 'Done 3').getSemanticsData().identifier, isEmpty);
    handle.dispose();
  });

  testWidgets('a disclosure heading and its identified button keep separate targets', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (w) => w
      ..button(1, [0, 0, 240, 44])
      ..says(1, added: _header, children: 3)
      ..text(2, [8, 12, 80, 20], 'Queued')
      ..says(2, identifier: 'queue-title')
      ..button(3, [120, 0, 44, 44])
      ..says(3, identifier: 'pin-action')
      ..text(4, [4, 12, 36, 20], 'Pin')
      ..children(3, [4])
      ..children(1, [2, 3])
      ..children(0, [1]));
    final heading = find1(tester, 'Queued');
    expect(heading.getSemanticsData().identifier, 'queue-title');
    final pin = find1(tester, 'Pin');
    expect(pin.getSemanticsData().identifier, 'pin-action');
    perform(pin, SemanticsAction.tap);
    expect(library.events.last, 'primary 3');
    perform(heading, SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    await change(tester, (w) => w.says(2));
    expect(find1(tester, 'Queued').getSemanticsData().identifier, isEmpty);
    expect(find1(tester, 'Pin').getSemanticsData().identifier, 'pin-action');
    handle.dispose();
  });

  testWidgets('a disclosure heading prefers its own identifier and rejects ambiguous titles', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (w) => w
      ..button(1, [0, 0, 240, 44])
      ..says(1, added: _header, identifier: 'own-heading', children: 3)
      ..text(2, [8, 12, 80, 20], 'In progress')
      ..says(2, identifier: 'first')
      ..text(3, [90, 12, 40, 20], '3')
      ..children(1, [2, 3])
      ..children(0, [1]));
    String identifier() => find1(tester, 'In progress, 3').getSemanticsData().identifier;
    expect(identifier(), 'own-heading');
    await change(tester, (w) => w
      ..says(1, added: _header, children: 3)
      ..says(3, identifier: 'second'));
    expect(identifier(), isEmpty);
    await change(tester, (w) => w.says(2));
    expect(identifier(), 'second');
    handle.dispose();
  });

  testWidgets('a disclosure heading offers its inner button as a named action', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (w) => w
      ..button(1, [0, 0, 240, 44])
      ..says(1, added: _header, children: 3)
      ..text(2, [8, 12, 80, 20], 'Sketches')
      ..button(3, [100, 6, 48, 32])
      ..text(4, [6, 6, 36, 20], 'Pin')
      ..children(3, [4])
      ..children(1, [2, 3])
      ..button(5, [0, 50, 240, 44])
      ..says(5, added: _header, children: 3)
      ..button(6, [8, 6, 56, 32])
      ..says(6, label: 'Assign')
      ..children(5, [6])
      ..children(0, [1, 5]));
    expect(labels(tester), ['Sketches', 'Assign']);
    for (final (title, action, target, child) in [('Sketches', 'Pin', 1, 3), ('Assign', 'Assign', 5, 6)]) {
      final node = find1(tester, title);
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton && data.flagsCollection.isHeader, isTrue);
      perform(node, SemanticsAction.tap);
      expect(library.events.last, 'primary $target');
      final id = data.customSemanticsActionIds!.single;
      expect(CustomSemanticsAction.getAction(id)!.label, action);
      perform(node, SemanticsAction.customAction, id);
      expect(library.events.last, 'primary $child');
    }
    handle.dispose();
  });

  testWidgets('implicit symbol names are fallbacks for both buttons and combined labels', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 240, 44])
      ..symbol(2, [0, 8, 24, 24], 'Favorite')
      ..text(3, [28, 8, 112, 24], 'Library')
      ..says(3, flags: 4)
      ..symbol(4, [200, 8, 24, 24], 'Go Down')
      ..children(1, [2, 3, 4])
      ..node(5, 0, [0, 52, 240, 44], () {})
      ..says(5, children: 3)
      ..symbol(6, [0, 8, 24, 24], 'Favorite')
      ..says(6, label: 'Pin')
      ..text(7, [28, 8, 112, 24], 'Oak')
      ..symbol(8, [200, 8, 24, 24], 'Go Down')
      ..children(5, [6, 7, 8])
      ..symbol(9, [0, 112, 24, 24], 'Favorite')
      ..children(0, [1, 5, 9]));
    expect(labels(tester), ['Library', 'Pin, Oak', 'Favorite']);
    final label = find1(tester, 'Library').getSemanticsData().attributedLabel;
    expect(label.attributes.single.range, const TextRange(start: 0, end: 7));
    await change(tester, (writer) => writer.says(3, flags: 1));
    expect(labels(tester), ['Favorite, Go Down', 'Pin, Oak', 'Favorite']);
    await change(tester, (writer) => writer.says(2, label: 'Bookmark'));
    expect(labels(tester), ['Bookmark', 'Pin, Oak', 'Favorite']);
    await change(tester, (writer) => writer.says(2, flags: 1));
    expect(labels(tester), ['Go Down', 'Pin, Oak', 'Favorite']);
    perform(find1(tester, 'Go Down'), SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    handle.dispose();
  });

  testWidgets('spelling ranges survive a combined button label', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 160, 50])
      ..text(2, [0, 0, 160, 50], 'Code A📘B')
      ..op(0xae, 2)
      ..i32(1)
      ..i32(5)
      ..i32(9)
      ..children(0, [1])
      ..children(1, [2]));
    final spoken = find1(tester, 'Code A📘B').getSemanticsData().attributedLabel;
    expect(spoken.attributes.single, isA<SpellOutStringAttribute>());
    expect(spoken.attributes.single.range, const TextRange(start: 5, end: 9));
    await change(tester, (writer) => writer
      ..op(0xae, 2)
      ..i32(0));
    expect(find1(tester, 'Code A📘B').getSemanticsData().attributedLabel.attributes, isEmpty);
    handle.dispose();
  });

  testWidgets('accessibility drag and drop actions use their declared points', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..text(1, [10, 10, 80, 40], 'Card')
      ..says(1)
      ..op(0xa2, 1)
      ..u8(1)
      ..op(0xaa, 1)
      ..u8(1)
      ..f32s([0.3, 0.3])
      ..string('card')
      ..u8(0)
      ..text(2, [130, 10, 80, 40], 'Tray')
      ..says(2)
      ..op(0xa2, 2)
      ..u8(2)
      ..op(0xaa, 2)
      ..u8(0)
      ..u8(1)
      ..f32s([0.25, 0.75])
      ..string('tray')
      ..children(0, [1, 2]));

    void act(String element, String action) {
      final node = find1(tester, element);
      final ids = node.getSemanticsData().customSemanticsActionIds ?? [];
      final id = ids.singleWhere((id) => CustomSemanticsAction.getAction(id)!.label == action);
      perform(node, SemanticsAction.customAction, id);
    }

    act('Card', 'Drag card');
    await tester.pump();
    expect(library.events.where((event) => event.startsWith('drag 0 1 ')), hasLength(1));
    act('Tray', 'Drop tray');
    await tester.pump();
    expect(library.events, contains('drag 2 2 20.0 30.0 1-1'));
    expect(find1(tester, 'Tray').getSemanticsData().customSemanticsActionIds ?? [], isEmpty);
    handle.dispose();
  });

  testWidgets('custom details survive grouping and combining without a name', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0, [0, 0, 100, 40], () {})
      ..says(1)
      ..text(2, [0, 0, 100, 40], 'Alice')
      ..children(1, [2])
      ..node(3, 2, [0, 40, 100, 40], () => writer.u32(red))
      ..says(3, children: 1)
      ..button(4, [0, 80, 100, 40])
      ..text(5, [0, 0, 100, 40], 'Bob')
      ..says(5)
      ..children(4, [5])
      ..children(0, [1, 3, 4])
      ..op(0x9e, 1)
      ..i32(1)
      ..string('Call')
      ..i32(0)
      ..op(0x9e, 3)
      ..i32(0)
      ..i32(1)
      ..string('Status')
      ..string('Online')
      ..u8(1)
      ..op(0x9e, 5)
      ..i32(1)
      ..string('Dial')
      ..i32(2)
      ..string('Status')
      ..string('Busy')
      ..u8(1)
      ..string('Note')
      ..string('Later')
      ..u8(0));
    expect(nodes(root(tester)).map((node) => node.hint), contains('Call'));
    expect(labels(tester), contains('Status, Online'));
    expect(find1(tester, 'Bob, Status, Busy').hint, 'Note, Later, Dial');
    handle.dispose();
  });

  testWidgets('a tap gesture keeps fields, scrolls and buttons separate', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0x90, [0, 0, 200, 200], () {
        writer..u8(8)..f32s([-1, -1, 15]);
      })
      ..says(1, actions: [(1, '')])
      ..field(2, [0, 0, 100, 40], '', 'name')
      ..node(3, 10, [0, 40, 200, 100], () => writer.scroll([200, 400]))
      ..button(4, [0, 0, 100, 40])
      ..says(4, label: 'Send')
      ..children(3, [4])
      ..children(1, [2, 3])
      ..children(0, [1]));
    expect(fields(tester).single.label, 'name');
    expect(find1(tester, 'Send').getSemanticsData().flagsCollection.isButton, isTrue);
    expect(nodes(root(tester)).any((node) => node.scrollExtentMax != null), isTrue);
    handle.dispose();
  });

  Iterable<String> focusedLabels(WidgetTester tester) => nodes(root(tester))
      .where((node) => !node.isMergedIntoParent && node.getSemanticsData().flagsCollection.isFocused == Tristate.isTrue)
      .map((node) => node.label);

  testWidgets('Windows traversal reports focus on the existing button or editor', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (w) => w
      ..button(1, [0, 0, 100, 40])
      ..says(1, label: 'Edit')
      ..field(2, [0, 50, 200, 40], 'One', 'Title')
      ..button(3, [0, 100, 100, 40])
      ..says(3, label: 'Apply')
      ..field(4, [0, 150, 200, 40], 'Two', 'Notes')
      ..button(5, [0, 200, 100, 40])
      ..says(5, label: 'Save')
      ..button(6, [0, 250, 100, 40])
      ..says(6, label: 'Cancel')
      ..children(0, [1, 2, 3, 4, 5, 6]));
    await tester.pumpAndSettle();
    final first = find1(tester, 'Edit');
    for (final label in ['Edit', 'Title', 'Apply', 'Notes', 'Save', 'Cancel']) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), [label]);
      expect(find1(tester, 'Edit'), same(first));
    }
    handle.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final sheet in [true, false]) {
    testWidgets('Windows removes the focused button when a ${sheet ? "sheet closes" : "row is deleted"}', (tester) async {
      await show(tester, (w) {
        w
          ..button(1, [0, 60, 100, 40])
          ..says(1, label: 'Keep')
          ..button(2, [0, 0, 100, 40])
          ..says(2, label: 'Remove');
        if (sheet) {
          w
            ..node(3, 0, [0, 0, 200, 200], () {})
            ..says(3, added: _modal)
            ..children(3, [2]);
        }
        w.children(0, [1, sheet ? 3 : 2]);
      });
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), ['Remove']);
      await change(tester, (w) {
        w.children(0, [1]);
        if (!sheet) w.op(5, 2);
      });
      expect(tester.takeException(), isNull);
      expect(labels(tester), ['Keep']);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), isEmpty);
      if (sheet) {
        // Reusing the very same scene node must not bring its old focus back.
        await change(tester, (w) => w.children(0, [1, 3]));
        expect(labels(tester), ['Remove']);
        expect(focusedLabels(tester), isEmpty);
        await change(tester, (w) => w.children(0, [1]));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), ['Keep']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  for (final editor in [false, true]) {
    testWidgets('Windows replaces a host with a focused ${editor ? "editor" : "button"} in one frame', (tester) async {
      await show(tester, (w) {
        if (editor) {
          w.field(1, [0, 0, 100, 40], 'One', 'Old');
        } else {
          w
            ..button(1, [0, 0, 100, 40])
            ..says(1, label: 'Old');
        }
        w.children(0, [1]);
      });
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), ['Old']);
      // Replace the host without an empty frame in between. The new scene reuses ID 1.
      await show(tester, (w) => w
        ..button(1, [0, 0, 100, 40])
        ..says(1, label: 'New')
        ..children(0, [1]));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusedLabels(tester), ['New']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('a bare Android host leaves button traversal and shortcuts to the app', (tester) async {
    await show(tester, (w) => w
      ..button(1, [0, 0, 100, 40])
      ..says(1, label: 'Edit')
      ..children(0, [1]));
    await tester.pumpAndSettle();
    for (final key in [LogicalKeyboardKey.tab, LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(find1(tester, 'Edit').getSemanticsData().flagsCollection.isFocused, Tristate.none);
    expect(library.events, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('focusable containers yield to editors and report removal once', (tester) async {
    await show(tester, (writer) => writer
      ..node(1, 0, [0, 0, 200, 200], () {})
      ..op(0xa0, 1)
      ..u8(0)
      ..field(2, [0, 0, 100, 40], '', 'name')
      ..children(1, [2])
      ..children(0, [1]));
    await tester.tapAt(const Offset(20, 20));
    await tester.pump();
    expect(library.events, contains('focusGained 2'));
    expect(library.events, isNot(contains('focusGained 1')));
    await tester.tapAt(const Offset(20, 100));
    await tester.pump();
    expect(library.events, contains('focusGained 1'));
    await change(tester, (writer) => writer..op(2, 1)..u8(0));
    await tester.pump();
    expect(library.events.where((event) => event == 'focusLost 1'), hasLength(1));
  });

  testWidgets('a tap gesture on a label keeps its activation', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0x90, [0, 0, 100, 40], () {
        writer..u8(8)..f32s([-1, -1, 15]);
      })
      ..says(1, actions: [(1, '')])
      ..text(2, [0, 0, 100, 40], 'Open')
      ..children(1, [2])
      ..children(0, [1]));
    expect(find1(tester, 'Open').getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });

  testWidgets('disabled, invisible and mask focus targets cannot take focus', (tester) async {
    await show(tester, (writer) {
      for (final (id, kind) in [(1, 0), (2, 6), (3, 0x66), (4, 11)]) {
        writer
          ..node(id, kind, [0, id * 40.0, 100, 40], () {
            if (kind == 6) writer.f32(0);
          })
          ..node(id + 4, 0, [0, 0, 100, 40], () {})
          ..op(0xa0, id + 4)
          ..u8(1)
          ..children(id, [id + 4]);
      }
      writer..says(1, flags: 2)..children(0, [1, 2, 3, 4]);
    });
    await tester.pump();
    expect(host.scene.focusAt(const Offset(20, 60)), isNull);
    expect(library.events.where((event) => event.startsWith('focusGained')), isEmpty);
  });

  // Replay keyboardBarStaysAboveSheetAndIgnoringPage with its real Swift hierarchy.
  const trace = String.fromEnvironment('BAR_TRACE');
  if (trace.isNotEmpty) {
    for (final kind in ['sheet', 'page']) {
      testWidgets('keyboard button above a $kind accepts touch and spoken activation', (tester) async {
        final handle = tester.ensureSemantics();
        tester.view
          ..devicePixelRatio = 2
          ..physicalSize = const Size(600, 1200);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        library = FakeLibrary(File('$trace/bar-$kind.bin').readAsBytesSync());
        host = SwiftHost.attach(library, images: ImageCatalog.empty);
        addTearDown(host.close);
        await tester.pumpWidget(SwiftView(host));
        await tester.pump();
        final ok = find1(tester, 'OK');
        expect(ok.getSemanticsData().flagsCollection.isButton, isTrue);
        expect(ok.rect.bottom, 420);
        expect(ok.rect.height, 48);
        await tester.tapAt(ok.rect.center);
        perform(ok, SemanticsAction.tap);
        final actions = library.events.where((event) => event.startsWith('primary')).toList();
        expect(actions, hasLength(2));
        expect(actions.first, actions.last);
        handle.dispose();
      });
    }
  }

  testWidgets('an interactive sheet above a modal excludes the page', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..field(1, [0, 0, 100, 40], '', 'page')
      ..node(2, 0, [0, 0, 200, 200], () {})
      ..says(2, added: _modal)
      ..text(3, [0, 0, 100, 40], 'parent')
      ..children(2, [3])
      ..text(4, [0, 100, 100, 40], 'child')
      ..children(0, [1, 2, 4]));
    expect(labels(tester), ['parent', 'child']);
    expect(host.scene.isCoveredByModal(host.scene.nodes[1]!), isTrue);
    expect(host.scene.isCoveredByModal(host.scene.nodes[4]!), isFalse);
    handle.dispose();
  });

  testWidgets('a scaled sheet button shares its painted, touch and spoken bounds', (tester) async {
    final handle = tester.ensureSemantics();
    const scale = 386 / 402;
    await show(tester, (writer) => writer
      ..node(1, 0x94, [8, 30, 386, 193], () => writer.f32(0))
      ..node(2, 0x60, [-8, -8, 402, 201], () => writer.f32s([0, 0, scale, scale, 0, .5, 1]))
      ..button(3, [10, 20, 100, 40])
      ..says(3, label: 'Save')
      ..node(4, 2, [0, 0, 100, 40], () => writer.u32(red))
      ..children(0, [1])
      ..children(1, [2])
      ..children(2, [3])
      ..children(3, [4]));

    const outside = Offset(16, 60), inside = Offset(20, 60);
    await tester.runAsync(() async {
      final painted = await pixels(host.scene);
      expect(painted(16, 60), clear);
      expect(painted(20, 60), red);
    });
    final save = find1(tester, 'Save');
    expect(save.rect.left, closeTo(8 + 10 * scale, 0.001));
    expect(save.rect.top, closeTo(30 + 20 * scale, 0.001));
    expect(save.rect.width, closeTo(100 * scale, 0.001));
    expect(save.rect.height, closeTo(40 * scale, 0.001));
    expect(save.rect.contains(outside), isFalse);
    expect(save.rect.contains(inside), isTrue);

    await tester.tapAt(outside);
    await tester.tapAt(inside);
    expect(library.events.where((event) => event.startsWith('primary')), ['primary 3']);
    perform(save, SemanticsAction.tap);
    expect(library.events.where((event) => event.startsWith('primary')), ['primary 3', 'primary 3']);
    handle.dispose();
  });

  testWidgets('texts, pictures and buttons in the order of Swift, a button as one stop', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      // Two columns: the first one is read first.
      ..text(1, [0, 0, 50, 20], 'a')
      ..text(2, [0, 40, 50, 20], 'b')
      ..text(3, [100, 0, 50, 20], 'c')
      ..picture(4, [100, 40, 20, 20], 'star')
      ..picture(5, [130, 40, 20, 20], '')
      ..button(6, [0, 100, 200, 40])
      ..text(7, [0, 0, 50, 20], 'Delete')
      ..text(8, [60, 0, 50, 20], 'all')
      ..children(6, [7, 8])
      ..button(9, [0, 150, 200, 40], flags: 2)
      ..text(10, [0, 0, 50, 20], 'Off')
      ..children(9, [10])
      ..children(0, [1, 2, 3, 4, 5, 6, 9]));
    expect(labels(tester), ['a', 'b', 'c', 'star', 'Delete, all', 'Off']);
    final button = find1(tester, 'Delete, all').getSemanticsData();
    expect((button.flagsCollection.isButton, button.flagsCollection.isEnabled, button.rect), (true, Tristate.isTrue, const Rect.fromLTWH(0, 100, 200, 40)));
    final off = find1(tester, 'Off').getSemanticsData();
    expect((off.flagsCollection.isEnabled, off.hasAction(SemanticsAction.tap)), (Tristate.isFalse, false));
    expect(find1(tester, 'star').getSemanticsData().flagsCollection.isImage, isTrue);
    perform(find1(tester, 'Delete, all'), SemanticsAction.tap);
    expect(library.events.last, 'primary 6');
    handle.dispose();
  });

  testWidgets('a styled button stops taking presses as soon as it is disabled', (tester) async {
    const point = Offset(40, 20);
    await show(tester, (w) => w
      ..button(1, [0, 0, 80, 40], flags: 5)
      ..says(1, flags: 2, label: 'Commit')
      ..children(0, [1]));
    // A custom ButtonStyle sends its enabled state with the accessibility
    // properties. Swift can change that state without resending the button.
    expect(host.scene.buttonAt(point), isNull);
    await tester.tapAt(point);
    expect(library.events, isEmpty);
    await change(tester, (w) => w.says(1, label: 'Commit'));
    expect(host.scene.buttonAt(point)?.id, 1);
    final finger = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 200));
    await change(tester, (w) => w.says(1, flags: 2, label: 'Commit'));
    await finger.up();
    expect(library.events.where((event) => event != 'frame'), ['pressed 1 1.0', 'pressed 1 0.0']);
    await change(tester, (w) => w.says(1, label: 'Commit'));
    await tester.tapAt(point);
    expect(library.events.last, 'primary 1');
  });

  testWidgets('a named menu and its combined face expose one button with the current value', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 200, 44])
      ..says(1, label: 'Orientation', value: 'Portrait')
      ..node(2, 0, [0, 0, 200, 44], () {})
      ..says(2, children: 3)
      ..text(3, [0, 0, 100, 44], 'Orientation')
      ..text(4, [100, 0, 100, 44], 'Portrait')
      ..children(2, [3, 4])
      ..children(1, [2])
      ..children(0, [1]));
    final android = defaultTargetPlatform == TargetPlatform.android;
    final label = android ? 'Orientation, Portrait' : 'Orientation';
    expect(labels(tester), [label]);
    final menu = find1(tester, label);
    final data = menu.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.value, android ? '' : 'Portrait');
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    perform(menu, SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    handle.dispose();
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('a text in an area with a tap takes the tap', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 200, 40], flags: 1)
      ..text(2, [0, 0, 50, 20], 'a')
      ..text(3, [60, 0, 50, 20], 'b')
      ..children(1, [2, 3])
      ..children(0, [1]));
    expect(labels(tester), ['a', 'b']);
    expect(find1(tester, 'b').getSemanticsData().flagsCollection.isButton, isFalse);
    perform(find1(tester, 'b'), SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    handle.dispose();
  });

  testWidgets('selection follows the row action and leaves nested controls alone', (tester) async {
    final handle = tester.ensureSemantics();
    const selected = 1 << 2;
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 300, 52], flags: 1)
      ..says(1, added: selected)
      ..button(2, [0, 0, 44, 52])
      ..says(2, label: 'Pin')
      ..text(3, [50, 15, 120, 22], 'Books')
      ..says(3, identifier: 'row-title')
      ..button(4, [256, 0, 44, 52])
      ..says(4, label: 'Collapse')
      ..children(1, [2, 3, 4])
      ..button(5, [0, 52, 300, 52], flags: 1)
      ..says(5, added: selected)
      ..button(6, [0, 0, 300, 52], flags: 5)
      ..says(6, label: 'Save')
      ..children(5, [6])
      ..children(0, [1, 5]));
    expect(labels(tester), ['Pin', 'Books', 'Collapse', 'Save']);
    for (final name in ['Books', 'Save']) {
      expect(find1(tester, name).getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
    }
    expect(find1(tester, 'Books').getSemanticsData().identifier, 'row-title');
    for (final name in ['Pin', 'Collapse']) {
      expect(find1(tester, name).getSemanticsData().flagsCollection.isSelected, Tristate.none);
    }
    for (final (name, target) in [('Books', 1), ('Pin', 2), ('Collapse', 4), ('Save', 6)]) {
      perform(find1(tester, name), SemanticsAction.tap);
      expect(library.events.last, 'primary $target');
    }
    handle.dispose();
  });

  testWidgets('a named area with a tap is one stop', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 40, 40], flags: 1)
      ..says(1, label: 'Delete')
      ..picture(2, [0, 0, 40, 40], 'trash')
      ..children(1, [2])
      ..children(0, [1]));
    expect(labels(tester), ['Delete']);
    perform(find1(tester, 'Delete'), SemanticsAction.tap);
    expect(library.events.last, 'primary 1');
    handle.dispose();
  });

  testWidgets('a context menu and swipe actions stay available on the separate row targets', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 13, [0, 0, 240, 52], () => writer.u8(32))
      ..says(1, actions: [(3, 'Reset')])
      ..node(2, 13, [0, 0, 240, 52], () => writer.u8(4))
      ..says(2, actions: [(4, '')])
      ..button(3, [0, 0, 240, 52], flags: 1)
      ..button(4, [8, 8, 36, 36])
      ..says(4, label: 'Finish Oak')
      ..text(5, [52, 12, 80, 20], 'Oak')
      ..button(6, [196, 8, 36, 36])
      ..says(6, label: 'Pin Oak')
      ..children(3, [4, 5, 6])
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]));
    expect(labels(tester), ['Finish Oak', 'Oak', 'Pin Oak']);
    for (final (label, target) in [('Finish Oak', 4), ('Oak', 3), ('Pin Oak', 6)]) {
      final node = find1(tester, label);
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton, label != 'Oak');
      perform(node, SemanticsAction.tap);
      expect(library.events.last, 'primary $target');
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
      perform(node, SemanticsAction.longPress);
      expect(library.events.last, 'accessibilityAction 2 0.0');
      final action = data.customSemanticsActionIds!.single;
      expect(CustomSemanticsAction.getAction(action)!.label, 'Reset');
      perform(node, SemanticsAction.customAction, action);
      expect(library.events.last, 'accessibilityAction 1 0.0');
    }
    expect(nodes(root(tester)).where((node) => node.getSemanticsData().hasAction(SemanticsAction.longPress)), hasLength(3));
    handle.dispose();
  });

  testWidgets('a single menu preserves the label and tap of the button it wraps', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 13, [0, 0, 240, 52], () => writer.u8(4))
      ..says(1, actions: [(4, '')])
      ..button(2, [8, 8, 36, 36])
      ..says(2, label: 'Details', identifier: 'details')
      ..children(1, [2])
      ..children(0, [1]));
    final button = find1(tester, 'Details');
    expect(button.getSemanticsData().identifier, 'details');
    expect(button.getSemanticsData().flagsCollection.isButton, isTrue);
    perform(button, SemanticsAction.tap);
    expect(library.events.last, 'primary 2');
    perform(button, SemanticsAction.longPress);
    expect(library.events.last, 'accessibilityAction 1 0.0');
    handle.dispose();
  });

  testWidgets('a menu with an explicit label still names its text once', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 13, [0, 0, 240, 52], () => writer.u8(4))
      ..says(1, label: 'Actions', actions: [(4, '')])
      ..text(2, [8, 8, 100, 36], 'Open')
      ..children(1, [2])
      ..children(0, [1]));
    expect(labels(tester), ['Actions']);
    perform(find1(tester, 'Actions'), SemanticsAction.longPress);
    expect(library.events.last, 'accessibilityAction 1 0.0');
    handle.dispose();
  });

  testWidgets('a phone row speaks its label and offers menu, delete and move actions', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 13, [0, 0, 250, 64], () {
        writer.u8(38);
        writer.f32s([40, 200]);
      })
      ..says(1, children: 3, actions: [(4, ''), (3, 'Delete'), (3, 'Move down')])
      ..button(2, [0, 0, 250, 64])
      ..text(3, [0, 0, 250, 64], 'Groceries')
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]));
    final row = find1(tester, 'Groceries');
    perform(row, SemanticsAction.longPress);
    expect(library.events.last, 'accessibilityAction 1 0.0');
    final actions = row.getSemanticsData().customSemanticsActionIds!;
    expect(actions.map((id) => CustomSemanticsAction.getAction(id)!.label), ['Delete', 'Move down']);
    perform(row, SemanticsAction.customAction, actions.last);
    expect(library.events.last, 'accessibilityAction 1 2.0');
    perform(row, SemanticsAction.tap);
    expect(library.events.last, 'primary 2');
    handle.dispose();
  });

  testWidgets('a combined row has the switch and the actions of what is in it, and leaves out disabled buttons', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0, [0, 0, 300, 40], () {})
      ..says(1, children: 3)
      ..button(2, [0, 0, 50, 20], flags: 5)
      ..says(2, flags: 2)
      ..text(3, [0, 0, 50, 20], 'off')
      ..children(2, [3])
      ..node(4, 2, [60, 0, 50, 20], () => writer.u32(red))
      ..says(4, label: 'Wi-Fi', children: 1, isOn: 1, actions: [(1, '')])
      ..text(5, [120, 0, 50, 20], 'x')
      ..says(5, actions: [(3, 'Delete')])
      ..text(6, [180, 0, 50, 20], 'y')
      ..says(6, actions: [(3, 'Delete')])
      ..children(1, [2, 4, 5, 6])
      ..children(0, [1]));
    final row = find1(tester, 'off, Wi-Fi, x, y');
    expect(row.getSemanticsData().flagsCollection.isToggled, Tristate.isFalse);
    perform(row, SemanticsAction.tap);
    expect(library.events.last, 'accessibilityAction 4 0.0');
    perform(row, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Delete')));
    expect(library.events.last, 'accessibilityAction 5 0.0');
    perform(row, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Delete 2')));
    expect(library.events.last, 'accessibilityAction 6 0.0');
    handle.dispose();
  });

  testWidgets('what the modifiers say', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..text(1, [0, 0, 50, 20], '5')
      ..says(1, label: 'Count', value: 'five', hint: 'Items', identifier: 'n', added: _header, level: 2, actions: [(3, 'Bump'), (5, ''), (6, ''), (2, '')])
      ..text(2, [0, 30, 50, 20], 'secret')
      ..says(2, flags: 1)
      ..node(3, 0, [0, 60, 200, 20], () {})
      ..says(3, children: 3)
      ..text(4, [0, 0, 50, 20], 'x')
      ..text(5, [60, 0, 50, 20], 'y')
      ..children(3, [4, 5])
      ..node(6, 2, [0, 90, 50, 20], () => writer.u32(red))
      ..says(6, label: 'Wi-Fi', children: 1, isOn: 2, actions: [(1, '')])
      ..text(7, [0, 120, 50, 20], 'last')
      ..text(8, [0, 150, 50, 20], 'first')
      ..says(8, priority: 1)
      ..children(0, [1, 2, 3, 6, 7, 8]));
    expect(labels(tester), ['first', 'Count', 'x, y', 'Wi-Fi', 'last']);
    final count = find1(tester, 'Count').getSemanticsData();
    expect((count.value, count.hint, count.identifier, count.headingLevel, count.flagsCollection.isHeader), ('five', 'Items', 'n', 2, true));
    perform(find1(tester, 'Count'), SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Bump')));
    expect(library.events.last, 'accessibilityAction 1 0.0');
    perform(find1(tester, 'Count'), SemanticsAction.increase);
    expect(library.events.last, 'accessibilityAction 1 1.0');
    perform(find1(tester, 'Count'), SemanticsAction.decrease);
    expect(library.events.last, 'accessibilityAction 1 2.0');
    perform(find1(tester, 'Count'), SemanticsAction.dismiss);
    expect(library.events.last, 'accessibilityAction 1 3.0');
    expect(find1(tester, 'Wi-Fi').getSemanticsData().flagsCollection.isToggled, Tristate.isTrue);
    perform(find1(tester, 'Wi-Fi'), SemanticsAction.tap);
    expect(library.events.last, 'accessibilityAction 6 0.0');
    // The same stop after a change, so a reader stays on it.
    final id = find1(tester, 'Count').id;
    await change(tester, (writer) => writer.says(1, label: 'New'));
    expect(find1(tester, 'New').id, id);
    handle.dispose();
  });

  testWidgets('a combined row does what its first button does, the others are its actions', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0, [0, 0, 200, 40], () {})
      ..says(1, children: 3)
      ..text(2, [0, 0, 50, 20], 'row')
      ..button(3, [60, 0, 50, 20])
      ..text(4, [0, 0, 50, 20], 'open')
      ..children(3, [4])
      ..button(5, [120, 0, 50, 20])
      ..text(6, [0, 0, 50, 20], 'delete')
      ..children(5, [6])
      ..children(1, [2, 3, 5])
      ..children(0, [1]));
    final row = find1(tester, 'row, open, delete');
    expect(labels(tester), ['row, open, delete']);
    perform(row, SemanticsAction.tap);
    expect(library.events.last, 'primary 3');
    perform(row, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'delete')));
    expect(library.events.last, 'primary 5');
    handle.dispose();
  });

  testWidgets('a modal blocks taps on underlying buttons and fields until dismissed', (tester) async {
    await show(tester, (writer) => writer
      ..button(1, [0, 0, 200, 40])
      ..field(2, [0, 50, 200, 40], '', 'name')
      ..node(3, 0, [0, 0, 200, 200], () {})
      ..says(3, added: _modal)
      ..button(4, [0, 0, 44, 44])
      ..children(3, [4])
      ..children(0, [1, 2, 3]));
    final scene = host.scene, field = scene.nodes[2]!;
    expect(scene.buttonAt(const Offset(10, 10))?.id, 4);
    expect(scene.buttonAt(const Offset(100, 20)), isNull);
    expect(scene.fieldAt(field, const Offset(100, 60)), isFalse);
    await change(tester, (writer) => writer.children(0, [1, 2]));
    expect(scene.buttonAt(const Offset(100, 20))?.id, 1);
    expect(scene.fieldAt(field, const Offset(100, 60)), isTrue);
  });

  testWidgets('submitting keeps the editor active until navigation retires its page', (tester) async {
    await show(tester, (writer) => writer
      ..node(1, 0, [0, 0, 300, 500], () {})
      ..node(2, 0, [0, 0, 300, 500], () {})
      ..field(3, [25, 400, 250, 44], '', 'Title')
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]));
    perform(fields(tester).single, SemanticsAction.tap);
    await tester.pump();
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await change(tester, (writer) => writer
      ..text(4, [25, 50, 250, 44], 'Result')
      ..children(2, [4, 3]));
    expect(library.events, contains('submit 3'));
    expect(tester.testTextInput.isVisible, isTrue);
    expect(host.focusedNode, 3);
    // Swift sends no update to the editor. Its enclosing level is now inactive.
    await change(tester, (writer) => writer
      ..says(1, flags: 1)
      ..op(2, 2)..u8(11)
      ..text(5, [25, 50, 250, 44], 'Details')
      ..children(0, [1, 5]));
    await tester.pump();
    expect(labels(tester), ['Details']);
    expect(host.focusedNode, isNull);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(library.events.where((e) => e == 'focusLost 3'), hasLength(1));
    await change(tester, (writer) => writer
      ..says(1)
      ..op(2, 2)..u8(0)
      ..children(0, [1]));
    await tester.pump();
    expect(fields(tester).single.label, 'Title');
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('behind a modal view and in a view without opacity nothing is read', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..text(1, [0, 0, 50, 20], 'page')
      ..field(2, [0, 30, 100, 20], '', 'name')
      ..node(3, 0, [0, 0, 200, 200], () {})
      ..says(3, added: _modal)
      ..text(4, [0, 0, 50, 20], 'sheet')
      ..node(5, 6, [0, 50, 100, 20], () => writer.f32(0))
      ..text(6, [0, 0, 50, 20], 'gone')
      ..children(5, [6])
      ..children(3, [4, 5])
      ..children(0, [1, 2, 3]));
    expect(labels(tester), ['sheet']);
    expect(fields(tester), isEmpty);
    await change(tester, (writer) => writer.says(3));
    expect(labels(tester), ['page', 'name', 'sheet']);
    expect(fields(tester).single.label, 'name');
    handle.dispose();
  });

  for (final secure in [false, true]) {
    for (final titled in [false, true]) {
      testWidgets('field keeps its spoken name through editing (secure=$secure, title=$titled)', (tester) async {
        final handle = tester.ensureSemantics();
        const value = 'sample';
        await show(tester, (writer) {
          writer.field(1, [0, 0, 200, 34], '', 'Prompt', secure: secure);
          if (titled) writer.says(1, label: 'Title');
          writer.field(2, [0, 40, 200, 34], value, 'Prompt', secure: secure, enabled: false);
          if (titled) writer.says(2, label: 'Title');
          writer.field(3, [0, 80, 200, 34], '', 'Prompt', secure: secure, enabled: false);
          if (titled) writer.says(3, label: 'Title');
          writer.children(0, [1, 2, 3]);
        });
        void check({required bool focused, required bool filled}) {
          final data = fields(tester).map((e) => e.getSemanticsData()).toList();
          expect(data, hasLength(3));
          for (final field in data) {
            expect(field.label, titled ? 'Title' : 'Prompt');
            expect(field.flagsCollection.isObscured, secure);
          }
          expect(data.first.flagsCollection.isFocused, focused ? Tristate.isTrue : Tristate.isFalse);
          expect(data[1].flagsCollection.isEnabled, Tristate.isFalse);
          expect(data.last.flagsCollection.isEnabled, Tristate.isFalse);
          expect(data.last.value, isEmpty);
          if (secure) {
            expect(data[1].value, '•' * value.length);
            expect(data.first.value, filled ? '•' * value.length : '');
            for (final node in nodes(root(tester))) {
              final spoken = node.getSemanticsData();
              expect([spoken.label, spoken.value, spoken.hint].join(), isNot(contains(value)));
            }
          } else {
            expect(data.first.value, filled ? value : '');
            expect(data[1].value, value);
          }
        }
        check(focused: false, filled: false);
        perform(fields(tester).first, SemanticsAction.tap);
        await tester.pump();
        await tester.pump();
        check(focused: true, filled: false);
        await tester.enterText(find.byType(EditableText).first, value);
        await tester.pump();
        check(focused: true, filled: true);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.pump();
        check(focused: false, filled: true);
        handle.dispose();
      });
    }
  }

  testWidgets('the debug count is one named button that reads the list after activation', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer..op(7, 0)..string('example'));
    final button = nodes(root(tester)).singleWhere((n) => !n.isMergedIntoParent && n.getSemanticsData().hasAction(SemanticsAction.tap));
    expect(button.label, '1 not supported');
    expect(button.rect.isEmpty, isFalse);
    expect(button.getSemanticsData().flagsCollection.isButton, isTrue);
    perform(button, SemanticsAction.tap);
    await tester.pump();
    expect(labels(tester), ['Not supported:\nexample']);
    handle.dispose();
  });

  testWidgets('empty unfocused fields have a name and physical bounds', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 0, [15, 30, 240, 160], () {})
      ..field(2, [10, 5, 170, 40], '', 'Search')
      ..field(3, [10, 65, 200, 44], '', 'Placeholder')
      ..says(3, label: 'Title', hint: 'Required')
      ..children(1, [2, 3])
      ..children(0, [1]));
    final editors = fields(tester).toList();
    expect(editors.map((node) => node.label), ['Search', 'Title']);
    Rect inViewPixels(SemanticsNode node) {
      var transform = Matrix4.identity();
      for (SemanticsNode? child = node; child != null; child = child.parent) {
        if (child.transform case final matrix?) transform = matrix.multiplied(transform);
      }
      return MatrixUtils.transformRect(transform, node.rect);
    }
    final ratio = tester.view.devicePixelRatio;
    final toPixels = Matrix4.diagonal3Values(ratio, ratio, 1);
    expect(editors.map(inViewPixels), [
      const Rect.fromLTWH(25, 35, 170, 40),
      const Rect.fromLTWH(25, 95, 200, 44),
    ].map((rect) => MatrixUtils.transformRect(toPixels, rect)));
    expect(editors.last.hint, 'Required');
    expect(editors.first.getSemanticsData().value, isEmpty);
    expect(editors.first.getSemanticsData().flagsCollection.isFocused, Tristate.isFalse);
    perform(editors.first, SemanticsAction.tap);
    await tester.pump();
    expect(library.events, contains('focusGained 2'));
    handle.dispose();
  });

  testWidgets('a text field is one stop in its place, with its name and Flutter\'s own editing', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..text(1, [0, 0, 50, 20], 'before')
      ..field(2, [0, 30, 100, 20], 'Ada', 'name')
      ..text(3, [0, 60, 50, 20], 'after')
      ..children(0, [1, 2, 3]));
    expect(labels(tester), ['before', 'name', 'after']);
    final field = find1(tester, 'name').getSemanticsData();
    expect((field.flagsCollection.isTextField, field.value), (true, 'Ada'));
    perform(find1(tester, 'name'), SemanticsAction.tap);
    await tester.pump();
    expect(library.events, contains('focusGained 2'));
    await change(tester, (writer) => writer.says(2, label: 'First name'));
    expect(labels(tester), ['before', 'First name', 'after']);
    handle.dispose();
  });

  testWidgets('the reader can refresh a short list, but a modal blocks a stale action', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) => writer
      ..node(1, 10, [0, 100, 200, 100], () => writer.scroll([200, 50], bounce: 4))
      ..children(0, [1]));
    final list = nodes(root(tester)).singleWhere((node) => node.scrollExtentMax != null);
    final action = list.getSemanticsData().customSemanticsActionIds!.single;
    perform(list, SemanticsAction.customAction, action);
    host.frame();
    expect(library.events, contains('gesture 1 -60.0 0.0 0.0'));
    library.events.clear();
    perform(list, SemanticsAction.customAction, action);
    await change(tester, (writer) => writer
      ..button(2, [0, 0, 200, 200])
      ..says(2, label: 'Modal', added: _modal)
      ..children(0, [1, 2]));
    host.releaseScroll(host.scene.nodes[1]!, -60);
    host.frame();
    expect(library.events.where((event) => event.startsWith('gesture')), hasLength(1));
    handle.dispose();
  });

  testWidgets('a reader scrolls, and finds what is scrolled away', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, (writer) {
      writer.node(1, 10, [0, 100, 200, 100], () => writer.scroll([200, 1000]));
      for (var row = 0; row < 5; row++) {
        writer.text(row + 2, [0, row * 40, 200, 40], 'row $row');
      }
      writer
        ..field(7, [0, 500, 200, 40], '', 'far')
        // Cut away inside of the list: no scrolling shows it.
        ..node(8, 7, [0, 600, 200, 0], () => writer.rectangle(0, 0, 200, 0))
        ..text(9, [0, 0, 200, 40], 'folded')
        ..children(8, [9])
        ..children(1, [2, 3, 4, 5, 6, 7, 8])
        ..children(0, [1]);
    });
    SemanticsNode list() => nodes(root(tester)).singleWhere((node) => node.scrollExtentMax != null);
    expect((list().scrollPosition, list().scrollExtentMax), (0, 900));
    expect(list().getSemanticsData().hasAction(SemanticsAction.scrollDown), isFalse);
    expect(find1(tester, 'row 2').rect, const Rect.fromLTWH(0, 180, 200, 20), reason: 'what is seen of it');
    expect(find1(tester, 'row 4').flagsCollection.isHidden, isTrue);
    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        host.frame();
      }
      await tester.pump();
    }

    perform(find1(tester, 'row 4'), SemanticsAction.showOnScreen);
    await settle();
    expect(host.scene.nodes[1]!.scrollOffset.dy, moreOrLessEquals(100, epsilon: 0.01));
    expect(find1(tester, 'row 4').flagsCollection.isHidden, isFalse);
    expect(find1(tester, 'row 0').flagsCollection.isHidden, isTrue);
    perform(list(), SemanticsAction.scrollUp);
    await settle();
    expect(list().scrollPosition, moreOrLessEquals(180, epsilon: 0.01));
    perform(list(), SemanticsAction.scrollDown);
    await settle();
    expect(list().scrollPosition, moreOrLessEquals(100, epsilon: 0.01));
    expect(labels(tester), isNot(contains('folded')));
    expect(find1(tester, 'far').flagsCollection.isHidden, isTrue);
    perform(find1(tester, 'far'), SemanticsAction.showOnScreen);
    await settle();
    expect(list().scrollPosition, moreOrLessEquals(440, epsilon: 0.01));
    expect(find1(tester, 'far').flagsCollection.isHidden, isFalse);
    handle.dispose();
  });
}
