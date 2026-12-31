import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

/// Use the same sequence of real pointer events on Android and in the linked
/// widget test. A promoted button must work both over the label and beside it.
Future<void> checkOutline(
  SwiftHost host, {
  required Future<void> Function(Offset, bool) tap,
  required void Function(String, bool, Object) check,
}) async {
  final nodes = host.scene.nodes.values;
  Rect bounds(SceneNode node) =>
      MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);
  Rect text(String title) =>
      bounds(nodes.firstWhere((n) => n.text?.string == title));
  bool shows(String title) =>
      nodes.any((n) => n.text?.string == title && n.visibleOpacity > 0.95);
  Rect expand() => bounds(
    nodes.singleWhere(
      (n) => n.kind == NodeKind.button && n.accessibility?.label == 'Expand',
    ),
  );
  Future<void> press(String title) => tap(text(title).center, false);
  void verify(String name, bool ok) {
    check(
      name,
      ok,
      nodes.map((n) => n.text?.string).whereType<String>().join(', '),
    );
  }

  final root = text('Books');
  final disclosure = expand();
  final blank = Offset(
    (text('Pin').right + disclosure.left) / 2,
    root.center.dy,
  );
  check(
    'target',
    disclosure.height >= 44 &&
        disclosure.width >= 44 &&
        blank.dx > text('Pin').right,
    disclosure,
  );
  await press('Pin');
  verify('embedded', shows('Pins 1') && !shows('Poetry'));
  await tap(root.center, true);
  verify(
    'label',
    shows('Poetry') && (text('Poetry').left - root.left - 20).abs() < 1,
  );
  await tap(blank, true);
  verify('space', !shows('Poetry') && expand().center == disclosure.center);

  await press('Select');
  await tap(expand().center, true);
  verify('chevron', shows('Poetry') && shows('None'));
  await press('Books');
  await press('Poetry');
  verify('replace', shows('IDs 2') && shows('Books'));
  await press('Edit');
  verify(
    'editing',
    shows('None') && (text('Books').left - root.left - 40).abs() < 1,
  );
  final marks = nodes
      .where((n) => n.kind == NodeKind.shape && n.visibleOpacity > 0.95)
      .map(bounds)
      .where((r) => (r.width - 22).abs() < 1 && (r.height - 22).abs() < 1);
  final circle = Offset(root.left + 12, root.center.dy);
  final aligned =
      marks.length == 3 &&
      marks.every((r) => (r.center.dx - circle.dx).abs() < 1);
  await tap(circle, false);
  verify('circle', aligned && shows('IDs 1'));
  await press('Poetry');
  verify('multiple', shows('IDs 12') && shows('Pins 1'));
  await press('Rename');
  verify('binding', shows('Verse') && !shows('Poetry') && shows('IDs 12'));
  await press('Save');
  verify('button', shows('IDs 123') && shows('Saves 0'));
  await tap(Offset(blank.dx, text('Save').center.dy), false);
  verify('deselect', shows('IDs 12') && shows('Saves 0'));
  await press('Done');
  await press('Save');
  verify(
    'normal',
    shows('None') &&
        shows('Saves 1') &&
        shows('Verse') &&
        host.scene.reports.isEmpty,
  );
}
