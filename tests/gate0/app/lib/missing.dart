/// Answers were missing after the usual time: do they come (late), or not (lost)? Logs what is still missing whenever that changes, and one
/// verdict. Returns whether something is lost. No plugin and no Swift in this file, so that a plain test can run it.
Future<bool> followMissing({
  required List<Object?> Function() missing,
  required void Function(String line) log,
  required Stopwatch sinceLastRestart,
  Duration limit = const Duration(minutes: 5),
  Duration step = const Duration(milliseconds: 50),
}) async {
  final end = sinceLastRestart.elapsed + limit;
  String? last;
  while (true) {
    final now = missing().join('; ');
    if (now != last) log('${sinceLastRestart.elapsedMilliseconds}ms after the last restart ${now.isEmpty ? 'all have come: LATE' : 'still missing: $now'}');
    last = now;
    if (now.isEmpty) return false;
    if (sinceLastRestart.elapsed > end) break;
    await Future<void>.delayed(step);
  }
  log('${limit.inMinutes} minutes without load, still missing: LOST');
  return true;
}
