import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show SemanticsNode;

/// Temporary inventory for a snapshot. A paint or layout never walks it.
class LiveResources {
  final paragraphs = Set<ui.Paragraph>.identity();
  final images = Set<ui.Image>.identity();
  final pictures = Set<ui.Picture>.identity();
  final semantics = Set<SemanticsNode>.identity();
  int dragImages = 0, dragPictures = 0;

  void addSemanticsTree(SemanticsNode root) {
    if (!semantics.add(root)) return;
    root.visitChildren((child) {
      addSemanticsTree(child);
      return true;
    });
  }
}
