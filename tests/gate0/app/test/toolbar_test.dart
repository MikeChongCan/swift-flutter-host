import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the consuming app bundles the selection toolbar icon font', () async {
    // The menu and its semantics still work when the More button draws a missing glyph.
    final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    final icons = fonts.where((font) => font['family'] == 'MaterialIcons');
    expect(icons, hasLength(1), reason: 'Set uses-material-design in the app pubspec.');
    final asset = icons.single['fonts'][0]['asset'] as String;
    expect((await rootBundle.load(asset)).lengthInBytes, greaterThan(0));
  });
}
