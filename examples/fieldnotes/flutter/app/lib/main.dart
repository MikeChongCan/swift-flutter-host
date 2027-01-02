import 'dart:ffi';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

void main(List<String> arguments) {
  SwiftHostBinding.ensureInitialized();
  final native = NativeLibrary.open('fieldnotes');
  final setup = native.library.lookupFunction<Void Function(Int32), void Function(int)>('fieldnotes_setup');
  final demo = const String.fromEnvironment('FIELDNOTES_DEMO') == '1' ||
      Platform.environment['FIELDNOTES_DEMO'] == '1' ||
      arguments.contains('FIELDNOTES_DEMO=1');
  setup(demo ? 1 : 0);
  final host = SwiftHost.attach(native);
  // Windows starts the program of a registered protocol with the link as an argument.
  arguments.where((argument) => argument.startsWith('fieldnotes://')).forEach(host.openURL);
  runApp(SwiftView(host));
}
