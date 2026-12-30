import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/http_policy.dart';

void main() {
  const download = 'background-download', upload = 'background-upload';
  const once = {download: 1, upload: 1};

  test('background success needs the Swift result and exactly one of each transfer', () {
    expect(backgroundResults(1, once), {download: true, upload: true});
    expect(backgroundResults(1, {download: 2}), {download: false, upload: false});
    expect(backgroundResults(0, once), {download: false, upload: false});
    expect(backgroundResults(-1, once), {download: false, upload: false});
  });

  test('background Swift failures use the full policy bit positions', () {
    expect(backgroundResults(-(1 << 13), once), {download: false, upload: true});
    expect(backgroundResults(-(1 << 14), once), {download: true, upload: false});
    expect(backgroundResults(-(3 << 13), once), {download: false, upload: false});
  });
}
