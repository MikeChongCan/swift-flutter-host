/// What a run may call passed. No Flutter in here, so that it has tests.

/// The parts that GATE_ONLY names, in the order of `parts`; null for all that the build runs. `parts`: name, and does a debug build leave it
/// out. A name that this build cannot run is an error: a run in which nothing is checked must not pass.
List<String> selectParts(String? only, Map<String, bool> parts, {required bool isDebug, required bool canRestart}) {
  if (only == null) return [for (final MapEntry(:key, :value) in parts.entries) if (!(value && isDebug)) key];
  final names = only.split(',').toSet();
  if (names.contains('restarts') && !canRestart) throw ArgumentError('GATE_ONLY: this build has no restarts');
  final unknown = names.difference({...parts.keys, 'restarts'});
  if (unknown.isNotEmpty) throw ArgumentError('GATE_ONLY: this build has no "${unknown.join('", "')}"');
  return parts.keys.where(names.contains).toList();
}

bool isGood({required int passed, required int total}) => total > 0 && passed == total;

/// Only a Windows restore has a show event and a deadline relative to it.
bool firstFrameOnTime(Duration? delay, {required bool afterShow}) =>
    !afterShow || (delay != null && delay <= const Duration(milliseconds: 200));

/// Has everything come that was asked for in all sessions, each once and without an error? `kinds`: what must have been asked for.
bool isNothingLost(Map<String, dynamic> ledger, Iterable<String> kinds) =>
    kinds.isNotEmpty &&
    kinds.every((kind) {
      final part = ledger[kind] as Map<String, dynamic>?;
      return part != null && part['asked'] as int > 0 && part['came'] == part['asked'] && part['twice'] == 0 && part['errors'] == 0;
    });
