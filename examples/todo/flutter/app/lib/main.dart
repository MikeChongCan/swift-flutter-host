import 'dart:ffi';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

void main(List<String> arguments) {
  SwiftHostBinding.ensureInitialized();
  final native = NativeLibrary.open('todo');
  final setup = native.library.lookupFunction<Void Function(Int32), void Function(int)>('todo_setup');
  final demo = const String.fromEnvironment('TODO_DEMO') == '1' ||
      Platform.environment['TODO_DEMO'] == '1' ||
      arguments.contains('TODO_DEMO=1');
  setup(demo ? 1 : 0);
  runApp(SwiftView(SwiftHost.attach(native)));
}
