import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'gate.dart';

/// Observe the actual route and focus. Only Swift asks for focus, and only
/// the Android window can confirm that a software keyboard is on screen.
Future<void> lateKeyboard() async {
  gate.result.value = '';
  final host = await gate.show(TestScene.lateKeyboard);
  var delivered = 0;
  void check() {
    final field = host.scene.fields.singleOrNull;
    if (field == null || host.focusedNode != field.id || !gate.shows('Focused') || !gate.shows('Links ${delivered + 1}')) return;
    unawaited(const MethodChannel('gate0').invokeMethod<void>('keyboardFocus', ++delivered));
  }

  void remove() {
    if (gate.shown.value == host) return;
    gate.shown.removeListener(remove);
    host.removeListener(check);
    FocusManager.instance.removeListener(check);
  }

  gate.shown.addListener(remove);
  host.addListener(check);
  FocusManager.instance.addListener(check);
  check();
}
