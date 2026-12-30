import 'package:flutter/widgets.dart';

import 'gate.dart';

Future<void> checkAudioAuthentication() async {
  final host = await gate.show(TestScene.audioAuthentication);
  gate.result.value = '';
  String? result(String name) => host.scene.nodes.values
      .map((node) => node.text?.string)
      .whereType<String>()
      .where(
        (text) =>
            text == '$name pending' ||
            text.startsWith('$name PASS ') ||
            text.startsWith('$name FAIL '),
      )
      .firstOrNull;

  final clock = Stopwatch()..start();
  const checks = ['Audio', 'Authentication'];
  while (clock.elapsedMilliseconds < 10_000 &&
      checks.any((name) => result(name)?.contains('pending') != false)) {
    await wait(40);
  }

  var passed = 0;
  for (final name in checks) {
    final line = result(name);
    final ok = line?.startsWith('$name PASS ') == true;
    if (ok) passed++;
    gate.log(
      'GATE A7 ${name.toLowerCase()} ${ok ? 'PASS' : 'FAIL'} ${line ?? 'no result'}',
    );
  }
  gate.log('GATE A7 DONE $passed/${checks.length}');

  // The two buttons let the operator verify the actual system prompts.
  String? last;
  gate.onFrame = () {
    final prompt = host.scene.nodes.values
        .map((node) => node.text?.string)
        .whereType<String>()
        .where(
          (value) =>
              value == 'Authentication granted' ||
              value.startsWith('Authentication ended '),
        )
        .firstOrNull;
    if (prompt != null && prompt != last) gate.log('GATE A7 info $prompt');
    last = prompt;
  };
  WidgetsBinding.instance.scheduleFrame();
}
