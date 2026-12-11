/// What a jump to one message found when it read the history around it
/// (`showAround`, `openAt` on each chat cubit).
///
/// The search index is why the misses are told apart. A result is a message
/// this device once read, and when the server no longer has it the index is
/// wrong about it in one of two ways, which need opposite fixes: a delete the
/// catch-up has not heard of yet means forget it, and history the server has
/// let go of means keep it as "Only on this device" (`SearchFeed.gone`).
enum AroundOutcome {
  /// In the list now.
  shown,

  /// On the server, but this device does not show it: it failed
  /// verification, or is sealed under a key the device lacks. Nothing is
  /// wrong with what the index holds.
  unshown,

  /// Not on the server, with older history still there: deleted. A reply
  /// removed along with what it answered leaves no record of its own, so
  /// this is the only way the index learns of it.
  deleted,

  /// Not on the server, and nothing older is either: removed by retention or
  /// the history cap, or with everything before it. Either way the server
  /// holds nothing at or before it.
  pastHistory,

  /// The server could not be asked.
  failed;

  /// Judged from the older half of the window: [olderRows] are the rows the
  /// server returned at and before [targetId], as it sent them, and [landed]
  /// whether the target made it into the list.
  ///
  /// The raw rows, not the opened ones: a row that failed to open is still a
  /// row the server has.
  static AroundOutcome judge(
    int targetId, {
    required bool landed,
    required List<Map<String, dynamic>> olderRows,
  }) {
    if (landed) return shown;
    final ids = [for (final r in olderRows) (r['id'] as num?)?.toInt()];
    if (ids.contains(targetId)) return unshown;
    return ids.any((id) => id != null && id < targetId) ? deleted : pastHistory;
  }
}
