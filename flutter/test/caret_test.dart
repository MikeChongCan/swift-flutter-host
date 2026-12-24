import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

void main() {
  int caret(String typed, int at, String kept, {bool fromApp = false}) =>
      SwiftTextFieldState.caret(TextEditingValue(text: typed, selection: TextSelection.collapsed(offset: at)), kept, fromApp: fromApp);

  test('the caret after the app has changed an edit', () {
    expect(caret('1234567', 7, '12345'), 5);
    expect(caret('1234', 4, '123-4'), 5);
    expect(caret('12x34', 3, '1234'), 2);
    expect(caret('hello', 2, 'bye', fromApp: true), 3, reason: 'to the end of what the app writes');
    expect(caret('ab', 1, '\u{1F600}'), 2, reason: 'not between the two halves of a character');
  });
}
