import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  final nodes = <int, Map<Symbol, dynamic>>{};

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _Recorder(nodes);
}

/// Read the incremental snapshots sent to the platform, while still building the
/// real semantics update. Widget-test node rectangles alone are local.
class _Recorder implements ui.SemanticsUpdateBuilder {
  _Recorder(this.nodes);
  final Map<int, Map<Symbol, dynamic>> nodes;
  final builder = ui.SemanticsUpdateBuilder();

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #updateNode) {
      nodes[call.namedArguments[#id] as int] = call.namedArguments;
      return Function.apply(builder.updateNode, call.positionalArguments, call.namedArguments);
    }
    if (call.memberName == #updateCustomAction) {
      return Function.apply(builder.updateCustomAction, call.positionalArguments, call.namedArguments);
    }
    return super.noSuchMethod(call);
  }

  @override
  ui.SemanticsUpdate build() => builder.build();
}

void _field(Writer writer, List<double> frame, {required bool secure}) {
  writer.node(1, 3, frame, () => writer
    ..u8(1)..string('Edit me')..i32(-1)..i32(-1)..string('Contact')
    ..f32(16)..u16(400)..u8(0)..u8(0)..u8(0)..u32(0xff000000)
    ..u8(1)..u8(secure ? 1 : 0)..u8(0)..u8(0));
  writer.children(0, [1]);
}

void _name(Writer writer, int id, String? label, {int children = 0, double priority = 0}) {
  writer..op(8, id)..u8(0)..u8(label == null ? 0 : 1);
  if (label != null) writer.string(label);
  writer
    ..u8(0)..u8(0)..u8(0)
    ..i32(0)..i32(0)..u8(0)..u8(children)..u8(0)..f32(priority)..i32(0);
}

typedef _Geometry = ({int id, Rect bounds, Rect parentBounds, Map<Symbol, dynamic> data});

_Geometry _fieldGeometry(_Binding binding, {bool hitTest = false, bool windows = false}) {
  final results = <_Geometry>[];
  void visit(int id, Matrix4 parentTransform, Rect parentBounds) {
    final data = binding.nodes[id]!;
    final localTransform = data[hitTest ? #hitTestTransform : #transform] as Float64List;
    final transform = parentTransform.multiplied(Matrix4.fromFloat64List(localTransform));
    final bounds = MatrixUtils.transformRect(transform, data[#rect] as Rect);
    final flags = data[#flags] as ui.SemanticsFlags;
    if (flags.isTextField && !flags.isHidden) results.add((id: id, bounds: bounds, parentBounds: parentBounds, data: data));
    final children = data[hitTest ? #childrenInHitTestOrder : #childrenInTraversalOrder] as Int32List;
    // Windows AXTree uses each parent's rectangle as the offset container
    // for its children, in addition to applying the parent's transform.
    if (windows) {
      final origin = (data[#rect] as Rect).topLeft;
      transform.translateByDouble(origin.dx, origin.dy, 0, 1);
    }
    for (final child in children) {
      visit(child, transform, bounds);
    }
  }

  visit(0, Matrix4.identity(), Rect.zero);
  return results.single;
}

void main() {
  final binding = _Binding();
  testWidgets('Windows keeps nested editor and button hit tests aligned through focus and movement', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    binding.nodes.clear();
    tester.view..devicePixelRatio = 2..physicalSize = const Size(640, 480);
    addTearDown(tester.view.reset);
    final writer = Writer();
    _field(writer, [30, 55, 130, 40], secure: false);
    writer.node(2, 0, [20, 35, 200, 150], () {});
    _name(writer, 2, 'Account', children: 2);
    writer.node(3, 4, [10, 5, 100, 35], () => writer.u8(3));
    _name(writer, 3, 'Save');
    writer.node(4, 0, [5, 10, 280, 210], () {});
    _name(writer, 4, 'Form', children: 2);
    writer..children(2, [3, 1])..children(4, [2])..children(0, [4]);
    final library = FakeLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));

    void check(Offset delta) {
      // Windows AX adds each container's rect origin to its descendants.
      // The transform must carry placement so Flutter hit testing agrees.
      for (final hitTest in [false, true]) {
        var transform = Matrix4.identity();
        for (final name in ['Form', 'Account', 'Save']) {
          final data = binding.nodes.values.singleWhere((node) => node[#label] == name);
          final local = data[hitTest ? #hitTestTransform : #transform] as Float64List;
          transform.multiply(Matrix4.fromFloat64List(local));
          final rect = data[#rect] as Rect;
          if (name == 'Save') {
            expect(MatrixUtils.transformRect(transform, rect), const Rect.fromLTWH(35, 50, 100, 35).shift(delta));
          } else {
            expect(rect.topLeft, Offset.zero, reason: name);
          }
        }
        final geometry = _fieldGeometry(binding, hitTest: hitTest);
        expect(geometry.bounds, const Rect.fromLTWH(110, 200, 260, 80).shift(delta * 2));
        expect(geometry.parentBounds, const Rect.fromLTWH(50, 90, 400, 300).shift(delta * 2));
      }
    }

    check(Offset.zero);
    final root = tester.getSemantics(find.byType(SwiftView));
    // Flutter's Windows delegate sends this for UI Automation SetFocus.
    root.owner!.performAction(_fieldGeometry(binding).id, SemanticsAction.didGainAccessibilityFocus);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    check(Offset.zero);
    final moved = Writer()..op(3, 2)..f32s([40, 50, 200, 150]);
    library.batch(moved.batch());
    host.frame();
    await tester.pump();
    check(const Offset(20, 15));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a focused field keeps its physical position when two accessibility groups change', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    binding.nodes.clear();
    tester.view..devicePixelRatio = 1.5..physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    final writer = Writer();
    _field(writer, [20, 20, 140, 40], secure: false);
    writer.node(2, 0, [100, 60, 350, 300], () {});
    writer.node(3, 0, [30, 20, 260, 200], () {});
    writer.node(4, 4, [20, 90, 100, 35], () => writer.u8(3));
    _name(writer, 2, 'Sheet', children: 2);
    _name(writer, 3, 'Account', children: 2);
    _name(writer, 4, 'Save');
    writer..children(3, [1, 4])..children(2, [3])..children(0, [2]);
    final library = FakeLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));

    final id = _fieldGeometry(binding).id;
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    var parent = const Rect.fromLTWH(195, 120, 390, 300);
    void check({required bool focused}) {
      for (final hitTest in [false, true]) {
        final geometry = _fieldGeometry(binding, hitTest: hitTest, windows: windows);
        expect(geometry.id, id);
        expect(geometry.bounds, const Rect.fromLTWH(225, 150, 210, 60));
        expect(geometry.parentBounds, parent);
        expect((geometry.data[#flags] as ui.SemanticsFlags).isFocused,
            focused ? ui.Tristate.isTrue : ui.Tristate.isFalse);
      }
    }

    check(focused: false);
    final owner = tester.getSemantics(find.byType(SwiftView)).owner!;
    owner.performAction(id, SemanticsAction.didGainAccessibilityFocus);
    await tester.pumpAndSettle();
    check(focused: windows);
    if (!windows) {
      expect(tester.testTextInput.isVisible, isFalse);
      owner.performAction(id, SemanticsAction.tap);
      await tester.pumpAndSettle();
    }
    check(focused: true);

    // Only the semantics parents change. The painted widget and its ID stay put.
    for (final group in [3, 2]) {
      final update = Writer();
      _name(update, group, null);
      library.batch(update.batch());
      host.frame();
      await tester.pumpAndSettle();
      parent = group == 3 ? const Rect.fromLTWH(150, 90, 525, 450) : const Rect.fromLTWH(0, 0, 1200, 900);
      check(focused: true);
    }
    if (windows) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      check(focused: false);
      final button = binding.nodes.values.singleWhere((node) => node[#label] == 'Save');
      expect((button[#flags] as ui.SemanticsFlags).isFocused, ui.Tristate.isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      check(focused: true);
    }
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  for (final secure in [false, true]) {
    testWidgets('Android field bounds follow the Flutter clip, focus and movement (secure=$secure)', (tester) async {
      SwiftHostBinding.acceptTestBinding();
      binding.nodes.clear();
      tester.view..devicePixelRatio = 2..physicalSize = const Size(600, 480);
      addTearDown(tester.view.reset);
      final writer = Writer();
      _field(writer, [40, 90, 130, 40], secure: secure);
      final library = FakeLibrary(writer.batch());
      final host = SwiftHost.attach(library);
      addTearDown(host.close);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Align(alignment: Alignment.topLeft, child: Padding(
          padding: const EdgeInsets.only(left: 15, top: 10),
          child: ClipRect(child: SizedBox(width: 200, height: 110, child: SwiftView(host))),
        )),
      ));

      final first = _fieldGeometry(binding);
      void check(Rect bounds, {required bool focused}) {
        for (final hitTest in [false, true]) {
          final geometry = _fieldGeometry(binding, hitTest: hitTest);
          expect(geometry.id, first.id, reason: 'retain the field across geometry and editing updates');
          expect(geometry.bounds, bounds, reason: 'Android receives actual physical bounds (hitTest=$hitTest)');
          expect(geometry.bounds.topLeft - geometry.parentBounds.topLeft, isNot(Offset.zero));
          expect(geometry.data[#label], 'Contact');
          expect(geometry.data[#value], secure ? '•••••••' : 'Edit me');
          final flags = geometry.data[#flags] as ui.SemanticsFlags;
          expect(flags.isFocused, focused ? ui.Tristate.isTrue : ui.Tristate.isFalse);
        }
      }

      const clipped = Rect.fromLTRB(110, 200, 370, 240);
      check(clipped, focused: false);
      final root = tester.getSemantics(find.byType(SwiftView));
      root.owner!.performAction(first.id, SemanticsAction.tap);
      await tester.pump();
      await tester.pump();
      check(clipped, focused: true);
      final editor = tester.widget<EditableText>(find.byType(EditableText));
      editor.controller.selection = const TextSelection.collapsed(offset: 3);
      await tester.pump();
      check(clipped, focused: true);

      final moved = Writer()..op(3, 1)..f32s([70, 60, 130, 40]);
      library.batch(moved.batch());
      host.frame();
      await tester.pump();
      check(const Rect.fromLTRB(170, 140, 430, 220), focused: true);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller, same(editor.controller));
      expect(editor.controller.selection, const TextSelection.collapsed(offset: 3));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('Windows uses the group origin once for nested buttons and editors', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    binding.nodes.clear();
    tester.view..devicePixelRatio = 1.5..physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    final writer = Writer();
    _field(writer, [20, 55, 130, 40], secure: false);
    writer.node(2, 0, [200, 10, 350, 350], () {});
    _name(writer, 2, 'Sheet', children: 2);
    writer.node(3, 0, [40, 30, 260, 200], () {});
    _name(writer, 3, 'Account', children: 2);
    writer.node(4, 4, [10, 5, 100, 35], () => writer.u8(3));
    _name(writer, 4, 'Save');
    writer..children(3, [1, 4])..children(2, [3])..children(0, [2]);
    final library = FakeLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    void check(Offset shift) {
      final field = _fieldGeometry(binding, windows: true);
      expect(field.bounds, const Rect.fromLTWH(390, 142.5, 195, 60).shift(shift));
      expect(field.parentBounds, const Rect.fromLTWH(360, 60, 390, 300).shift(shift));
      expect(_fieldGeometry(binding).bounds, field.bounds);
      final save = binding.nodes.values.singleWhere((node) => node[#label] == 'Save');
      final transform = Matrix4.fromFloat64List(save[#transform] as Float64List);
      expect(MatrixUtils.transformRect(transform, save[#rect] as Rect), const Rect.fromLTWH(10, 5, 100, 35));
    }
    check(Offset.zero);
    await tester.tapAt(const Offset(280, 110));
    await tester.pumpAndSettle();
    check(Offset.zero);
    final moved = Writer()..op(3, 2)..f32s([120, 40, 350, 350]);
    library.batch(moved.batch());
    host.frame();
    await tester.pump();
    check(const Offset(-120, 45));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a field keeps its bounds and sort priority in a Swift accessibility group', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    binding.nodes.clear();
    tester.view..devicePixelRatio = 2..physicalSize = const Size(600, 480);
    addTearDown(tester.view.reset);
    final writer = Writer();
    _field(writer, [30, 55, 130, 40], secure: false);
    writer.node(2, 0, [20, 35, 200, 170], () {});
    _name(writer, 2, 'Account', children: 2);
    writer.node(3, 4, [10, 5, 100, 35], () => writer.u8(3));
    _name(writer, 3, 'Save');
    _name(writer, 1, 'Contact', priority: 1);
    writer..children(2, [3, 1])..children(0, [2]);
    final library = FakeLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));

    final geometry = _fieldGeometry(binding);
    expect(geometry.bounds, const Rect.fromLTRB(100, 180, 360, 260));
    expect(geometry.parentBounds, const Rect.fromLTRB(40, 70, 440, 410));
    expect(_fieldGeometry(binding, hitTest: true).bounds, geometry.bounds);
    final group = binding.nodes.values.singleWhere((node) => node[#label] == 'Account');
    final children = group[#childrenInTraversalOrder] as Int32List;
    expect(children.map((id) => binding.nodes[id]![#label]), ['Contact', 'Save']);

    // Inspect the payload, not just the tree in memory. A label edit
    // must not resend the group or an unchanged native text field.
    binding.nodes.clear();
    final update = Writer();
    _name(update, 3, 'Send');
    library.batch(update.batch());
    host.frame();
    await tester.pump();
    expect(binding.nodes.keys, [children.last]);
    expect(binding.nodes[children.last]![#label], 'Send');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
