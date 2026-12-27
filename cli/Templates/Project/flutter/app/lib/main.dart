import 'dart:ffi';

import 'package:flutter/widgets.dart';
import 'package:swift_host/swift_host.dart';

void main() {
  SwiftHostBinding.ensureInitialized();
  final native = NativeLibrary.open('app_bridge');
  final setup = native.library.lookupFunction<Void Function(), void Function()>('app_setup');
  setup();
  runApp(SwiftView(SwiftHost.attach(native)));
}
