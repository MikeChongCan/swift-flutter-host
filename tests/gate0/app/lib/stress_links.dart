part of 'phone_probes.dart';

// A long run uses the linked test's virtual vsyncs. A release phone uses
// the real display clock, including every transition and the keyboard.
int? stressLinkCycles;
// The linked tester can also walk Flutter's composited layer tree.
int Function()? stressFramePictures;

Map<String, int> _linkSample(SwiftHost host) {
  final dart = host.debugMetrics;
  return {
    'attributes': gate.stressSample(0),
    'render': gate.stressSample(2),
    'callbacks': gate.stressSample(3),
    'subscriptions': gate.stressSample(4),
    'owners': gate.stressSample(5),
    'retired': gate.stressSample(6),
    'pages': gate.stressSample(7),
    'environment': gate.stressSample(8),
    'nodes': dart.sceneNodes,
    'layouts': dart.textLayouts,
    'cached': dart.sharedTextLayouts,
    'semantics': dart.semanticsNodes,
    'images': dart.images,
    'ffi': dart.ffiBuffers + dart.sharedFfiBuffers,
    'bytes': dart.ffiBytes + dart.sharedFfiBytes,
    'pictures': dart.pictures,
    if (stressFramePictures case final read?) 'framePictures': read(),
  };
}

Future<void> _stressLinks(SwiftHost host, _Check check) async {
  const warmup = 3;
  final cycles = stressLinkCycles ?? 12;
  if (cycles < 1) throw ArgumentError.value(cycles);
  final binding = WidgetsBinding.instance;
  final semantics = binding.ensureSemantics();
  var cycle = 0, peakSubscriptions = 0, peakCallbacks = 0, peakPages = 0;
  Map<String, int>? baseline;
  final growth = <String, int>{};

  void require(bool ok, String step) {
    if (!ok) {
      final labels = host.scene.nodes.values.map((node) => node.text?.string).whereType<String>().take(12);
      throw StateError('cycle=$cycle $step labels=$labels');
    }
  }

  bool visible(String title) => host.scene.nodes.values.any((node) =>
      node.text?.string == title && node.visibleOpacity > .95 && node.isTouchable);

  Future<void> settle(String title) async {
    await gate.frame();
    // Wait for the outgoing page, including the last layout notification.
    await wait(460);
    await gate.frame();
    await gate.frame();
    require(visible(title), 'expected $title');
  }

  Future<void> open(String route, String title) async {
    require(host.openURL('gate-view://$route'), 'open $route');
    await settle(title);
  }

  Future<void> back(String title) async {
    require(host.handleBack(), 'Back to $title');
    await settle(title);
  }

  void sample(String step) {
    final values = _linkSample(host);
    peakSubscriptions = math.max(peakSubscriptions, values['subscriptions']!);
    require(values.values.every((n) => n >= 0), 'unavailable counter at $step');
    peakPages = math.max(peakPages, values['pages']!);
    peakCallbacks = math.max(peakCallbacks, values['callbacks']!);
    if (cycle <= warmup + 1 || cycle == warmup + cycles || (cycle - warmup) % 25 == 0) {
      gate.log('GATE stress-links info cycle=$cycle $step $values');
    }
    if (step != 'resume') return;
    require(values['pages'] == 0 && values['subscriptions'] == 0 && values['retired'] == 0,
        'retained destination at home $values');
    if (cycle == warmup) baseline = values;
    if (cycle <= warmup) return;
    for (final entry in values.entries) {
      final delta = entry.value - baseline![entry.key]!;
      if (delta > (growth[entry.key] ?? 0)) growth[entry.key] = delta;
    }
  }

  Future<void> search() async {
    await open('search', 'Search catalog');
    final field = host.scene.fields.singleWhere((node) => node.accessibility?.identifier == 'stress-links-query');
    final state = _stressEditorState(host, field.id);
    final editor = state.editableTextKey.currentState!;
    editor.requestKeyboard();
    await gate.frame();
    await gate.frame();
    require(state.focus.hasFocus, 'keyboard focus');
    for (final text in ['a', 'al']) {
      editor.userUpdateTextEditingValue(
        TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)),
        SelectionChangedCause.keyboard,
      );
      await gate.frame();
      await gate.frame();
    }
    require(visible('Alpine Atlas') && visible('Coral Coast') && !visible('Maple Trail'), 'highlighted results');
    sample('results');
    // The IME consumes the first Back. Only the second Back pops the route.
    state.focus.unfocus();
    await gate.frame();
    await gate.frame();
    require(!state.focus.hasFocus && visible('Search catalog'), 'keyboard dismissed');
    await back('Catalog home');
    sample('search');
  }

  Future<void> settings() async {
    await _stressTap(_stressButton(host, 'Open settings'));
    await settle('Reading option 1');
    final scroll = host.scene.scrolls.single;
    final target = _bounds(scroll);
    final pointer = ++_stressPointer;
    var position = target.center.translate(0, target.height / 4);
    var time = Duration(seconds: cycle);
    binding.handlePointerEvent(PointerDownEvent(pointer: pointer, position: position, timeStamp: time));
    for (int i = 0; i < 4; i++) {
      final delta = Offset(0, -target.height / 8);
      position += delta;
      time += const Duration(milliseconds: 40);
      binding.handlePointerEvent(PointerMoveEvent(pointer: pointer, position: position, delta: delta, timeStamp: time));
      await gate.frame();
    }
    time += const Duration(milliseconds: 180);
    binding.handlePointerEvent(PointerUpEvent(pointer: pointer, position: position, timeStamp: time));
    await gate.frame();
    await gate.frame();
    require(scroll.scrollOffset.dy > target.height / 5, 'form scroll');
    sample('form');
    await back('Catalog home');
    sample('settings');
  }

  try {
    await gate.frame();
    for (cycle = 1; cycle <= warmup + cycles; cycle++) {
      await open('shelf', 'Alpine Atlas');
      sample('shelf');
      await _stressTap(_stressButton(host, 'Alpine Atlas'));
      await settle('Catalog detail');
      await back('Alpine Atlas');
      sample('detail');
      await search();
      await open('shelf', 'Alpine Atlas');
      await back('Catalog home');
      sample('reopen');
      await settings();
      // Exercise the active session's actual Android lifecycle path without
      // backgrounding the test driver or replacing the Flutter engine.
      for (final phase in [AppLifecycleState.inactive, AppLifecycleState.paused,
        AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        host.didChangeAppLifecycleState(phase);
        await gate.frame();
      }
      await gate.frame();
      require(visible('Catalog home'), 'resume');
      sample('resume');
    }
    final sampled = ['attributes', 'render', 'environment', 'nodes', 'layouts', 'semantics', 'ffi', 'bytes']
        .every((key) => baseline![key]! > 0);
    check('cycles', sampled && peakCallbacks > 0 && peakSubscriptions > 0 && peakPages > 0,
        'warmup=$warmup cycles=$cycles callbacks=$peakCallbacks subscriptions=$peakSubscriptions pages=$peakPages');
    check('flat', growth.isEmpty, 'baseline=$baseline positive growth=$growth');
  } finally {
    semantics.dispose();
  }
}
