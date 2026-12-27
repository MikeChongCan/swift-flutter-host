import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';

// Observe the same merged values and transforms Flutter sends to the engine.
class _Binding extends AutomatedTestWidgetsFlutterBinding {
  final updates = <int, Map<Symbol, dynamic>>{};

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _Updates(updates);
}

class _Updates implements ui.SemanticsUpdateBuilder {
  _Updates(this.nodes);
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

// SessionTests.session, 390 × 844 at 3× with 44/34 safe insets. A NavigationLink
// in a List pushes a List with .searchable inside NavigationStack. The fixture
// concatenates takeBatch() at the root and every 100 ms through the push.
Iterable<Uint8List> _frames() sync* {
  final bytes = File('test/fixtures/bottom_search.bin').readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  var start = 0;
  while (start < bytes.length) {
    final length = data.getUint32(start + 16, Endian.little);
    if (length < 24) throw const FormatException('Invalid batch length');
    yield Uint8List.sublistView(bytes, start, start + length);
    start += length;
  }
}

void _checkField(_Binding binding, WidgetTester tester) {
  final fields = <Rect>[];
  // Updates are incremental. Only follow nodes still reachable from the root.
  void visit(int id, Matrix4 parent) {
    final node = binding.updates[id]!;
    final matrix = parent.multiplied(Matrix4.fromFloat64List(node[#transform] as Float64List));
    final flags = node[#flags] as ui.SemanticsFlags;
    if (flags.isTextField) {
      expect(flags.isHidden, isFalse);
      expect(flags.isFocused, ui.Tristate.isFalse);
      expect(node[#value], isEmpty);
      expect([node[#label], node[#hint]], contains('Search titles and notes'));
      fields.add(MatrixUtils.transformRect(matrix, node[#rect] as Rect));
    }
    for (final child in node[#childrenInTraversalOrder] as Int32List) {
      visit(child, matrix);
    }
  }

  visit(0, Matrix4.identity());
  final painted = tester.getRect(find.byType(SwiftTextField));
  expect(painted, const Rect.fromLTWH(70, 768, 280, 20));
  expect(fields, [MatrixUtils.transformRect(Matrix4.diagonal3Values(3, 3, 1), painted)]);
}

void main() {
  final binding = _Binding();
  for (final early in [true, false]) {
    testWidgets('empty bottom search exports prompt and bounds with semantics enabled ${early ? "before" : "after"} push', (tester) async {
      SwiftHostBinding.acceptTestBinding();
      binding.updates.clear();
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.viewPadding = const FakeViewPadding(top: 132, bottom: 102);
      tester.view.padding = const FakeViewPadding(top: 132, bottom: 102);
      addTearDown(tester.view.reset);

      final frames = _frames().toList();
      final library = FakeLibrary(frames.first);
      final host = SwiftHost.attach(library);
      addTearDown(host.close);
      var handle = early ? tester.ensureSemantics() : null;
      try {
        await tester.pumpWidget(SwiftView(host));
        await tester.pumpAndSettle();
        for (final frame in frames.skip(1)) {
          library.batch(frame);
          host.frame();
          await tester.pump();
        }
        await tester.pumpAndSettle();
        handle ??= tester.ensureSemantics();
        await tester.pumpAndSettle();
        _checkField(binding, tester);
      } finally {
        handle?.dispose();
      }
    }, semanticsEnabled: false, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
