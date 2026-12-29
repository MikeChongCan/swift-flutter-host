import 'dart:ffi';

import 'gate.dart';

/// Opt in with --es cold network. See docs/network-android.md for the LAN fixture.
Future<void> localNetwork() async {
  // Select the engine that owns the activity lifecycle and LAN permissions.
  await gate.show(TestScene.life);
  final check = gate.library.lookupFunction<Int32 Function(Int32), int Function(int)>('gate0_local_network');
  final elapsed = Stopwatch()..start();
  var result = check(1);
  while (result == 0 && elapsed.elapsed < const Duration(seconds: 50)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    result = check(0);
  }
  gate.check('network', result == 1, 'Swift=$result');
}
