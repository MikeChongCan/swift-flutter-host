import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

import 'gate.dart';

/// Check 6: text through the platform's own input connection. Dart, Swift and the input method must hold the same.
Future<void> typing() async {
  await gate.show(TestScene.fields);
  gate.host.perform(gate.clearFields);
  await gate.frame();
  final fields = gate.host.scene.fields.toList();
  SceneNode named(String placeholder) => fields.firstWhere((node) => node.field!.placeholder == placeholder);
  final message = _Field(named('message'), 'message'), limited = _Field(named('limited'), 'limited');
  final note = _Field(fields.firstWhere((node) => node.field!.isMultiline), 'note');
  final before = gate.session();

  await gate.guard('6-focus-message', message.focus);
  await gate.guard('6-compose', () async {
    for (final text in const ['n', 'ni', 'ni h', 'ni ha', 'ni hao']) {
      await gate.script([_compose(text)]);
    }
  });
  await message.expect('6a-pinyin', [_commit('你好')], '你好');

  // The tap clears the field; the key comes in the same turn, before anything that was posted.
  final send = _touch(gate.button('send'));
  await message.expect('6b-hello', [{'do': 'select', 'start': 0, 'end': 2}, _commit('hello')], 'hello');
  await message.expect('6c-send-then-key', [send, _commit('x')], 'x');
  await message.expect('6d-send-then-key-composed', [_commit(' and '), _compose('ni'), send, if (Platform.isWindows) {'do': 'cancelled'}, _commit('x')], 'x');
  await message.expect('6e-send-then-pinyin', [_commit('yz'), send, _compose('n'), _compose('ni'), _commit('你')], '你');
  final sent = gate.report()['sent'];
  gate.check('6f-sent', '$sent' == '[hello, x and ni, xyz]', sent);

  await gate.guard('6-focus-limited', limited.focus);
  await limited.expect('6g-limit', [_commit('123'), _commit('4567')], '12345');
  await limited.expect('6h-limit-key', [_commit('8')], '12345');
  // The second key deletes from what the app made of the first one. On Windows Flutter itself deletes.
  if (Platform.isAndroid) await limited.expect('6o-limit-then-delete', [_commit('6'), {'do': 'delete', 'count': 1}], '1234');
  await gate.guard('6i-composing-over-limit', () async {
    await limited.run([{'do': 'delete', 'count': Platform.isAndroid ? 1 : 2}, _compose('ni')]);
    final platform = await gate.script([_compose('ni ha')]), value = limited.state.controller.value;
    final isComposing = value.isComposingRangeValid && !value.composing.isCollapsed && (Platform.isWindows || platform['composing'] == true);
    final composed = value.text, kept = gate.report()['limited'];
    gate.check('6i-composing-over-limit', isComposing && composed == '123ni ha' && kept == '123ni', 'shown="$composed" binding="$kept" composing=$isComposing');
  });
  await limited.expect('6j-commit-over-limit', [_commit('你好吗')], '123你好');

  await gate.guard('6-focus-note', note.focus);
  await note.expect('6k-selection', [{'do': 'select', 'start': 4, 'end': 7}], 'one two three', start: 4, end: 7);
  await note.expect('6l-replace', [_commit('2')], 'one 2 three', start: 5, end: 5);
  await note.expect('6m-app-selects', [_touch(gate.button('select all'))], 'one 2 three', start: 0, end: 11);

  // Only the send during "ni" may have ended a composition.
  final ended = message.state.endedCompositions + limited.state.endedCompositions + note.state.endedCompositions, after = gate.session();
  gate.check(
    '6n-counters',
    ended == 1 && after.orderErrors == before.orderErrors && after.refusedEdits == before.refusedEdits && after.measuresOutsideCall == 0 && after.failedMeasures == 0,
    'compositions ended=$ended $after',
  );
}

Map<String, Object> _compose(String text) => {'do': 'compose', 'text': text};
Map<String, Object> _commit(String text) => {'do': 'commit', 'text': text};
Map<String, Object> _touch(SceneNode node) {
  final ratio = WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
  final center = (node.position + node.frame.size.center(Offset.zero)) * ratio;
  return {'do': 'touch', 'x': center.dx, 'y': center.dy};
}

class _Field {
  _Field(this.node, this.name);
  final SceneNode node;
  final String name;

  SwiftTextFieldState get state {
    SwiftTextFieldState? found;
    void visit(Element element) {
      if (element is StatefulElement && element.state is SwiftTextFieldState && (element.widget as SwiftTextField).node.id == node.id) {
        found = element.state as SwiftTextFieldState;
      }
      if (found == null) element.visitChildren(visit);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root == null) throw StateError('no root element');
    visit(root);
    return found ?? (throw StateError('field $name is not on screen'));
  }

  Future<void> focus() async {
    await gate.script([_touch(node)]);
    await gate.frame();
    await wait(200);
    if (!state.focus.hasFocus) throw StateError('field $name has no focus');
    await gate.script([{'do': 'connect'}]);
  }

  /// Runs the steps with nothing that the app posts between them, compares, and compares again when everything posted has run.
  Future<void> expect(String check, List<Map<String, Object>> steps, String text, {int? start, int? end}) =>
      gate.guard(check, () => _expect(check, steps, text, start: start, end: end));

  Future<void> _expect(String check, List<Map<String, Object>> steps, String text, {int? start, int? end}) async {
    final first = start ?? text.length, last = end ?? text.length;
    final now = await run(steps);
    final atOnce = _compare(now, text, first, last);
    await gate.frame();
    await wait(150);
    final later = _compare(await gate.script(const []), text, first, last);
    final next = Platform.isWindows && name == 'message' ? await _nextKey(text) : null;
    final isPassed = atOnce == null && later == null && next == null;
    gate.check(check, isPassed, isPassed ? '"$text" $first..$last' : 'at once: ${atOnce ?? 'ok'}; later: ${later ?? 'ok'}; next key: ${next ?? 'ok'}');
  }

  /// All steps in one turn. On Windows Flutter itself, not the input method, selects and deletes.
  Future<Map<String, dynamic>> run(List<Map<String, Object>> steps) async {
    var rest = steps;
    while (Platform.isWindows && rest.isNotEmpty && const ['select', 'delete'].contains(rest.first['do'])) {
      final step = rest.first, controller = state.controller, value = controller.value;
      if (step['do'] == 'select') {
        controller.selection = TextSelection(baseOffset: step['start']! as int, extentOffset: step['end']! as int);
      } else {
        final end = value.selection.end, start = end - (step['count']! as int);
        controller.value = TextEditingValue(text: value.text.replaceRange(start, end, ''), selection: TextSelection.collapsed(offset: start));
      }
      await wait(50);
      rest = rest.sublist(1);
    }
    return gate.script(rest);
  }

  /// Windows does not show what its text plugin holds. The next key does: the plugin sends its whole text with it.
  Future<String?> _nextKey(String text) async {
    await gate.script([_commit('q')]);
    final value = state.controller.value.text;
    await run([{'do': 'delete', 'count': 1}]);
    return value == '${text}q' && state.controller.text == text ? null : '"$value"';
  }

  String? _compare(Map<String, dynamic> method, String text, int start, int end) {
    final report = gate.report(), value = state.controller.value;
    final dart = '"${value.text}" ${value.selection.start}..${value.selection.end}';
    final platform = '"${method['text']}" ${method['start']}..${method['end']}';
    final expected = '"$text" $start..$end';
    final content = report[name];
    // Only the note has a selection binding.
    final swift = content is String ? '"$content" $start..$end' : '"${(content as Map)['text']}" ${content['start']}..${content['end']}';
    return dart == expected && (Platform.isWindows || platform == expected) && swift == expected ? null : 'dart $dart, swift $swift, input method $platform, expected $expected';
  }
}

/// Use the real IME for insets and the platform input connection for deterministic edits.
/// Progress lives in Swift, so a process restart cannot pass for an activity restart.
Future<void> secondSession() async {
  final progress = gate.progress;
  final index = progress['session2'] as int? ?? 0;
  if (index == 0) {
    progress
      ..['passed'] = 0
      ..['total'] = 0;
  }
  final host = await gate.show(TestScene.session2);
  await gate.platform('attached');
  gate.result.value = '';
  final name = ['first', 'recreate', 'replace'][index];
  if (index > 0) {
    final expected = index == 1 ? RegExp(r'^end \d+, attach \d+$') : RegExp(r'^attach \d+, end \d+$');
    for (var i = 0; i < 50 && !expected.hasMatch(await gate.engines()); i++) {
      await wait(100);
    }
    final order = await gate.engines();
    gate.check('$name-order', expected.hasMatch(order) && host.session > (progress['previousSession'] as int), '$order session=${host.session}');
  }
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  for (var i = 0; i < 30 && view.viewInsets.bottom > 0; i++) {
    await wait(100);
  }
  await gate.frame();
  final field = _Field(host.scene.fields.single, 'Entry');
  final before = field.node.position.dy;
  final disabled = !gate.button('Continue').isEnabled;
  await field.focus();
  await gate.script([_commit('ab')]);
  for (var i = 0; i < 40 && (view.viewInsets.bottom == 0 || !gate.shows('Received')); i++) {
    await wait(100);
  }
  await wait(400);
  final after = host.scene.fields.single.position.dy;
  gate.check('$name-focus', gate.shows('Focused'), 'session=${host.session}');
  gate.check('$name-edit', disabled && gate.shows('Received') && gate.button('Continue').isEnabled, gate.session());
  gate.check('$name-keyboard', view.viewInsets.bottom > 0 && after < before, 'inset=${view.viewInsets.bottom} y=$before -> $after');
  await gate.script([_touch(gate.button('Continue'))]);
  await wait(700);
  gate.check('$name-service', gate.shows('Status received'), 'notification permission status');
  final consumed = host.handleBack();
  await wait(700);
  gate.check('$name-back', consumed && !host.canGoBack && !gate.shows('Status received'), 'handled=$consumed');
  if (index == 2) {
    progress.remove('session2');
    return;
  }
  progress
    ..['previousSession'] = host.session
    ..['session2'] = index + 1;
  gate.save();
  await gate.platform(index == 0 ? 'recreate' : 'replace');
  await wait(20000);
  throw StateError('Activity did not end');
}
