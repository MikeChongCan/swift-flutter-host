import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode, TargetPlatform;

// Let widget tests override the platform. In AOT the VM can fold the OS check
// and remove Windows traversal, focus and group transforms from Android apps.
bool get isWindowsHost => kDebugMode ? defaultTargetPlatform == TargetPlatform.windows : Platform.isWindows;
