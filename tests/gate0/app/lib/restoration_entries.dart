import 'dart:io' show pid;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'gate.dart';

// The first three launches and the last launcher tap are driven from outside.
// Rotate the phone's window after B, then force Activity recreation as well.
// Count the actual onOpenURL calls and check the rendered destination.
Future<void> restorationEntries() async {
  final host = await gate.show(TestScene.restorationEntries);
  gate.result.value = '';
  await wait(750);
  await gate.frame();
  List<String> labels() => host.scene.nodes.values.map((n) => n.text?.string).whereType<String>().toList();
  final start = labels().where((text) => text.startsWith('Start ')).singleOrNull;
  final fields = start?.split(' ') ?? [];
  final visit = fields.length == 4 ? int.tryParse(fields[1]) : null;
  const steps = ['prepare', 'link-a', 'link-b', 'recreate', 'launcher'];
  if (visit == null || visit < 0 || visit >= steps.length) {
    gate.log('GATE entries state FAIL pid=$pid rendered=${labels()}');
    gate.log('GATE entries DONE 0/1');
    return;
  }

  final name = 'entries-${steps[visit]}';
  int passed = 0, total = 0;
  void check(String item, bool ok, String details) {
    total++;
    if (ok) passed++;
    gate.log('GATE $name $item ${ok ? "PASS" : "FAIL"} $details');
  }

  final old = int.tryParse(fields[2]) ?? -1;
  final from = ['home', 'home', 'a', 'b', 'b'][visit];
  final page = ['home', 'a', 'b', 'b', 'b'][visit];
  final link = visit == 1 || visit == 2 ? 'gate-view://$page' : null;
  final validProcess = visit == 0 ? old == 0 : old > 0 && ((old == pid) == (visit == 3));
  check('restored', validProcess && fields[3] == from, '$start pid=$pid');
  bool matches() => gate.shows('Page $page') && gate.shows(link ?? 'None') && gate.shows('Links ${link == null ? 0 : 1}');
  check('destination', matches(), '${labels()}');

  if (visit == 2) {
    final view = WidgetsBinding.instance.platformDispatcher.views.single;
    bool wide() => view.physicalSize.width > view.physicalSize.height;
    final previous = wide();
    try {
      await SystemChrome.setPreferredOrientations([previous ? DeviceOrientation.portraitUp : DeviceOrientation.landscapeLeft]);
      for (int i = 0; i < 60 && wide() == previous; ++i) {
        await wait(50);
      }
      await wait(500);
      await gate.frame();
      check('rotation', wide() != previous && matches(), '${view.physicalSize} ${labels()}');
    } finally {
      await SystemChrome.setPreferredOrientations([]);
    }
    await wait(750);
    await gate.frame();
    check('no-replay', matches(), '${labels()}');
  }
  gate.log('GATE $name DONE $passed/$total');
  if (visit == 2 && passed == total) await gate.platform('recreate');
}
