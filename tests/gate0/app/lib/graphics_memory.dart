part of 'phone_probes.dart';

const graphicsPages = {
  'mem-empty': TestScene.memoryEmpty,
  'mem-list': TestScene.memoryList,
  'mem-title': TestScene.memoryTitle,
  'mem-material': TestScene.memoryMaterial,
  'mem-edge': TestScene.memoryEdge,
  'mem-layer': TestScene.memoryLayer,
  'mem-full': TestScene.memoryFull,
  'mem-glass': TestScene.memoryGlass,
  'mem-bottom': TestScene.memoryBottom,
  'mem-sheet': TestScene.memorySheet,
  'mem-live-sheet': TestScene.memoryLiveSheet,
  'mem-combined': TestScene.memoryCombined,
  'mem-flat': TestScene.memoryFlat,
  'mem-controls': TestScene.memoryControls,
};

// Stop requesting frames once the last layout or sheet animation has settled.
// Leave the page on screen. Even one screenshot here would alter the allocation
// we want the external sampler to measure.
Future<void> checkGraphicsPage(TestScene page, SwiftHost host, _Check check) async {
  final scene = host.scene, profile = scene.profile!;
  final sheet = page == TestScene.memorySheet || page == TestScene.memoryLiveSheet;
  var quiet = 0, frames = 0;
  void changed() => quiet = 0;
  host.addListener(changed);
  try {
    while (frames < 240 && quiet < 4) {
      frames++;
      quiet++;
      await gate.frame();
      if (sheet && scene.singleSheet?.offsetY != 0) quiet = 0;
    }
  } finally {
    host.removeListener(changed);
  }
  final view = WidgetsBinding.instance.platformDispatcher.views.single;
  final viewport = Offset.zero & (view.physicalSize / view.devicePixelRatio);
  final nodes = scene.nodes.values;
  final cards = nodes.where((n) => n.text?.string.startsWith('Card ') == true).length;
  final many = page == TestScene.memoryControls;
  final titled = many || page == TestScene.memoryTitle || page == TestScene.memoryBottom ||
      page == TestScene.memoryCombined || page == TestScene.memoryFlat;
  final hasBar = !many && titled && page != TestScene.memoryTitle;
  final hasList = page != TestScene.memoryEmpty;
  final content = hasList
      ? cards > 0 && cards < 1200 && scene.scrolls.any((n) => n.scroll!.extent.height > viewport.height)
      : cards == 0 && scene.scrolls.isEmpty && nodes.any((n) => n.kind == NodeKind.color && _bounds(n).width > 0);
  check('content', content && gate.shows('Cards') == titled && gate.shows('Browse') == hasBar &&
      gate.shows('Close card') == sheet && gate.shows('1,200 cards') == many, 'cards=$cards nodes=${nodes.length} size=${view.physicalSize} dpr=${view.devicePixelRatio}');

  final surfaces = nodes.where((n) => n.glass != null && n.visibleOpacity > 0 && viewport.overlaps(_bounds(n)));
  final materials = surfaces.where((n) => n.glass!.isMaterial).length;
  final glass = surfaces.length - materials;
  final wantMaterial = many || page == TestScene.memoryMaterial || page == TestScene.memoryBottom || page == TestScene.memoryCombined;
  final wantGlass = page == TestScene.memoryGlass || page == TestScene.memoryCombined;
  final live = page == TestScene.memoryLiveSheet;
  final fullBar = !many || (materials == 1 &&
      (_bounds(surfaces.singleWhere((n) => n.glass!.isMaterial)).width - _bounds(scene.scrolls.single).width).abs() < 1);
  check('backdrop', materials == (wantMaterial ? 1 : 0) && glass == (many ? 6 : wantGlass ? 2 : 0) && fullBar &&
      profile.controlBlurs == materials + glass && (profile.liveBlurs > 0) == live &&
      (profile.glassBytes > 0) == (page == TestScene.memorySheet),
      'material=$materials glass=$glass controlBlurs=${profile.controlBlurs} livePaints=${profile.liveBlurs} sheetBytes=${profile.glassBytes}');

  final edges = nodes.where((n) => n.scrollEdges != null).length;
  final layers = nodes.where((n) => n.layer?.active == true).map(_bounds).toList();
  final layerOK = switch (page) {
    TestScene.memoryLayer => layers.length == 1 && layers.single.size == const Size.square(48),
    TestScene.memoryFull => layers.length == 1 && layers.single.height >= viewport.height * .7,
    _ => layers.isEmpty,
  };
  check('layers', edges == (page == TestScene.memoryEdge ? 1 : 0) && layerOK,
      'edges=$edges groups=$layers effectPaints=${profile.effectLayers}');
  check('settled', quiet == 4 && scene.reports.isEmpty, 'frames=$frames quiet=$quiet reports=${scene.reports}');
}
