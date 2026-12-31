part of 'phone_probes.dart';

SceneNode _stressButton(SwiftHost host, String title) {
  final label = host.scene.nodes.values.singleWhere((node) => node.text?.string == title && node.isTouchable);
  for (SceneNode? node = label; node != null; node = node.parent) {
    if (node.kind == NodeKind.button) return node;
  }
  throw StateError('No button for $title');
}

Future<void> _stressChat(SwiftHost host, _Check check) async {
  const marker = 'stress-chat-';
  const bodyMarker = 'stress-chat-body-';
  final scroll = host.scene.scrolls.single;
  final binding = WidgetsBinding.instance;
  final heights = <double>{};
  var hasReactionDecoration = false;

  bool inChat(SceneNode node) {
    for (var ancestor = node.parent; ancestor != null; ancestor = ancestor.parent) {
      if (ancestor == scroll) return true;
    }
    return false;
  }

  Iterable<SceneNode> visibleText() {
    final viewport = _bounds(scroll);
    return host.scene.nodes.values.where((node) =>
      node.kind == NodeKind.text && inChat(node) && node.visibleOpacity > 0 && viewport.overlaps(_bounds(node)));
  }

  Map<int, SceneNode> visibleMessages() {
    final messages = <int, SceneNode>{};
    for (final node in visibleText()) {
      final name = node.accessibility?.identifier;
      if (name == null || !name.startsWith(marker)) continue;
      final id = int.tryParse(name.substring(marker.length));
      if (id != null) messages[id] = node;
      if (name.startsWith(bodyMarker)) heights.add(_bounds(node).height);
      if (name.startsWith('stress-chat-reaction-')) hasReactionDecoration = true;
    }
    return messages;
  }

  bool shows(String text) => host.scene.nodes.values.any((node) => node.text?.string == text && node.visibleOpacity > 0);
  bool showsReaction() => visibleText().any((node) => node.text?.string == 'Liked');

  Future<Map<int, SceneNode>> go(String button, int id) async {
    await _tap(_stressButton(host, button));
    var visible = visibleMessages();
    for (var frame = 0; frame < 24 && !visible.containsKey(id); frame++) {
      await gate.frame();
      visible = visibleMessages();
    }
    return visible;
  }

  final latest = await go('Latest', 999);
  check('history', shows('1000 messages') && latest.containsKey(999), 'mounted=${latest.keys.toList()}');
  await _tap(_stressButton(host, 'React'));
  check('reaction', showsReaction(), 'the reaction changed while its bubble was mounted');

  final earlier = await go('Earlier', 0);
  check('earlier', earlier.containsKey(0) && !earlier.containsKey(999), 'visible=${earlier.keys.toList()}');
  final middle = await go('Middle', 480);
  check('middle', middle.containsKey(480), 'visible=${middle.keys.toList()}');

  // A slow finger leaves the viewport where it was dragged. Use the real
  // Flutter gesture arena and take a frame between moves in both harnesses.
  var pointer = 100, time = Duration.zero, emptyFrames = 0, moves = 0;
  final travel = math.min(180.0, _bounds(scroll).height * 0.45);
  if (travel < 40) throw StateError('The chat viewport is too small to drag');
  Future<void> drag(double distance) async {
    final before = scroll.scrollOffset.dy;
    final start = _bounds(scroll).center.translate(0, -distance / 2);
    final id = ++pointer;
    time += const Duration(milliseconds: 200);
    binding.handlePointerEvent(PointerDownEvent(pointer: id, position: start, timeStamp: time));
    var last = start;
    for (var step = 1; step <= 8; step++) {
      final point = start.translate(0, distance * step / 8);
      time += const Duration(milliseconds: 24);
      binding.handlePointerEvent(PointerMoveEvent(pointer: id, position: point, delta: point - last, timeStamp: time));
      last = point;
      await gate.frame();
      if (visibleMessages().isEmpty) emptyFrames++;
    }
    time += const Duration(milliseconds: 160);
    binding.handlePointerEvent(PointerMoveEvent(pointer: id, position: last, timeStamp: time));
    binding.handlePointerEvent(PointerUpEvent(pointer: id, position: last, timeStamp: time));
    await gate.frame();
    await gate.frame();
    final moved = scroll.scrollOffset.dy - before;
    if (moved * distance < 0 && moved.abs() >= travel / 4) moves++;
  }

  for (var turn = 0; turn < 4; turn++) {
    await drag(-travel);
    await drag(travel);
  }
  check('scroll', moves == 8 && emptyFrames == 0, 'directions=$moves/8 blank-frames=$emptyFrames');
  final heightDifference = heights.isEmpty ? 0 : heights.reduce(math.max) - heights.reduce(math.min);
  check('bubble-layout', heightDifference > 8 && hasReactionDecoration,
    'body-height-spread=$heightDifference conditional-reaction=$hasReactionDecoration');

  final returned = await go('Latest', 999);
  check('retained-reaction', returned.containsKey(999) && showsReaction(), 'the last bubble kept its reaction after leaving the viewport');

  final reading = await go('Middle', 480);
  final before = reading[480] == null ? null : _bounds(reading[480]!).top;
  await _tap(_stressButton(host, 'Send'));
  final stillReading = visibleMessages()[480];
  check('live-append', shows('1001 messages') && before != null && stillReading != null &&
    (_bounds(stillReading).top - before).abs() <= 2, 'the older message remains at its reading position');

  final reply = await go('Latest', 1000);
  final body = visibleText().where((node) => node.accessibility?.identifier == '${bodyMarker}1000').singleOrNull;
  check('reply', reply.containsKey(1000) && body?.text?.string == 'I’ll bring the trail map.' &&
    (body?.paragraph?.height ?? 0) > 0, 'the new reply has text and a shaped paragraph');
}

SwiftTextFieldState _stressEditorState(SwiftHost host, int id) {
  SwiftTextFieldState? found;
  void visit(Element element) {
    final widget = element.widget;
    if (element is StatefulElement && widget is SwiftTextField && widget.node.id == id && identical(widget.host, host)) {
      found = element.state as SwiftTextFieldState;
      return;
    }
    if (found == null) element.visitChildren(visit);
  }
  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return found ?? (throw StateError('The editor $id is not mounted'));
}

Future<void> _stressEditor(SwiftHost host, _Check check) async {
  SceneNode field() => host.scene.fields.singleWhere((node) => node.accessibility?.identifier == 'stress-editor');
  bool showsBytes(String text) => host.scene.nodes.values.any((node) => node.text?.string == '${utf8.encode(text).length} bytes');
  final original = field();
  final initial = original.field!.text;
  const unicode = 'cafe\u0301 · 東京 · 🧭 · شمال';
  check('initial-document', utf8.encode(initial).length == 50 * 1024 && initial.startsWith('Field notes\n\n') &&
    initial.contains(unicode) && initial.endsWith('\nEnd of notes\n') && showsBytes(initial),
    'bytes=${utf8.encode(initial).length} utf16=${initial.length}');

  final state = _stressEditorState(host, original.id);
  final editor = state.editableTextKey.currentState!;
  editor.requestKeyboard();
  await gate.frame();
  await gate.frame();
  check('focus', state.focus.hasFocus && host.focusedNode == original.id, 'editor=${original.id}');
  if (!state.focus.hasFocus) return;

  var expected = initial;
  Future<void> select(int start, int end) async {
    editor.userUpdateTextEditingValue(TextEditingValue(text: expected, selection: TextSelection(baseOffset: start, extentOffset: end)),
      SelectionChangedCause.keyboard);
    await gate.frame();
  }

  Future<void> replace(String step, String from, String to, {int after = 0}) async {
    final start = expected.indexOf(from, after);
    if (start < 0) throw StateError('The document is missing the $step edit range');
    final end = start + from.length;
    await select(start, end);
    final selection = state.controller.selection;
    expected = expected.replaceRange(start, end, to);
    final caret = start + to.length;
    editor.userUpdateTextEditingValue(TextEditingValue(text: expected, selection: TextSelection.collapsed(offset: caret)),
      SelectionChangedCause.keyboard);
    await gate.frame();
    final actual = state.controller.value;
    check(step, selection.start == start && selection.end == end && actual.text == expected &&
      actual.selection.isCollapsed && actual.selection.start == caret && showsBytes(expected),
      'selection=$start..$end caret=${actual.selection.start} bytes=${utf8.encode(actual.text).length}');
  }

  await replace('head-edit', 'Field notes', 'Trail notes — dawn');
  await replace('canonical-edit', 'cafe\u0301', 'café', after: expected.length ~/ 3);
  await replace('middle-unicode-edit', 'cafe\u0301', 'café de l’orée 🧩', after: expected.length ~/ 2);
  await replace('tail-edit', 'End of notes', 'Fin — 続く 🪁', after: expected.length ~/ 2);

  final spanStart = expected.indexOf('Entry 0:');
  if (spanStart < 0) throw StateError('The layout sample was removed from the document');
  final spanEnd = expected.indexOf('\n', spanStart);
  final selectionStart = expected.indexOf(unicode);
  if (spanEnd < 0 || selectionStart < 0) throw StateError('The layout sample was removed from the document');
  final selectionEnd = selectionStart + unicode.length;
  await select(selectionStart, selectionEnd);

  ({double width, double wrappedHeight, List<Rect> glyphs}) shape(EditableTextState input) {
    final render = input.renderEditable;
    final first = render.getLocalRectForCaret(TextPosition(offset: spanStart));
    final last = render.getLocalRectForCaret(TextPosition(offset: spanEnd));
    final selection = TextSelection(baseOffset: selectionStart, extentOffset: selectionEnd);
    return (width: render.size.width, wrappedHeight: last.bottom - first.top,
      glyphs: render.getBoxesForSelection(selection).map((box) => box.toRect()).toList());
  }

  final wide = shape(editor);
  await _tap(_stressButton(host, 'Narrow'));
  final narrow = shape(editor);
  bool shaped(List<Rect> boxes) => boxes.every((box) => box.isFinite) && boxes.any((box) => !box.isEmpty);
  check('reflow', narrow.width + 32 < wide.width && narrow.wrappedHeight > wide.wrappedHeight &&
    shaped(wide.glyphs) && shaped(narrow.glyphs) && state.controller.text == expected,
    'width=${wide.width}→${narrow.width} wrap=${wide.wrappedHeight}→${narrow.wrappedHeight} boxes=${narrow.glyphs.length}');

  // Remount through Swift so a surviving Flutter controller cannot hide loss
  // in the binding or in the wire representation of the selection.
  await _tap(_stressButton(host, 'Reopen'));
  final reopened = field();
  final restored = _stressEditorState(host, reopened.id);
  final content = reopened.field!, selection = restored.controller.selection;
  final after = shape(restored.editableTextKey.currentState!);
  check('swift-readback', reopened.id != original.id && !identical(state, restored) && content.text == expected &&
    restored.controller.text == expected && content.selectionStart == selectionStart && content.selectionEnd == selectionEnd &&
    selection.start == selectionStart && selection.end == selectionEnd && showsBytes(expected),
    'bytes=${utf8.encode(content.text).length} selection=${content.selectionStart}..${content.selectionEnd}');
  final shapeMatches = shaped(narrow.glyphs) && shaped(after.glyphs) && narrow.glyphs.length == after.glyphs.length &&
      after.glyphs.indexed.every((entry) => _matches(
        entry.$2.shift(-after.glyphs.first.topLeft), narrow.glyphs[entry.$1].shift(-narrow.glyphs.first.topLeft)));
  check('restored-shape', shapeMatches && (after.width - narrow.width).abs() <= 1 &&
    (after.wrappedHeight - narrow.wrappedHeight).abs() <= 1,
    'width=${after.width} wrap=${after.wrappedHeight} boxes=${after.glyphs.length}');
}
