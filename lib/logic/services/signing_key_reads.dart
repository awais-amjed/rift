import 'dart:async';

/// Reads members' sign-in keys for one server: each id once at a time, and
/// again by itself after a read fails.
///
/// A signed game or `here` waits on its sender's key (signed presence), and
/// nothing else would ask again: the member list reads keys when presence
/// changes, and a `here` waiting for one changes nothing there. So a single
/// failed read at launch left a member's join undrawn.
class SigningKeyReads {
  SigningKeyReads({
    required Future<Map<String, String>?> Function(List<String> ids) read,
    required Map<String, String> Function() held,
    required void Function(Map<String, String> found) onFound,
    this.retryAfter = defaultRetryAfter,
  }) : _read = read,
       _held = held,
       _onFound = onFound;

  /// How long to wait before each read after a failure, the last repeated
  /// for as long as they fail.
  static const defaultRetryAfter = [
    Duration(seconds: 5),
    Duration(seconds: 20),
    Duration(minutes: 1),
  ];

  final List<Duration> retryAfter;
  final Future<Map<String, String>?> Function(List<String> ids) _read;
  final Map<String, String> Function() _held;
  final void Function(Map<String, String> found) _onFound;

  final Set<String> _reading = {};
  final Set<String> _failed = {};
  int _failures = 0;
  Timer? _retry;
  bool _disposed = false;

  /// Reads the keys of [ids] that are neither held nor being read.
  Future<void> want(Iterable<String> ids) async {
    if (_disposed) return;
    final held = _held();
    final wanted = [
      for (final id in {...ids})
        if (!held.containsKey(id) && !_reading.contains(id)) id,
    ];
    if (wanted.isEmpty) return;
    _reading.addAll(wanted);
    final found = await _read(wanted);
    _reading.removeAll(wanted);
    if (_disposed) return;
    if (found == null) {
      _failed.addAll(wanted);
      _scheduleRetry();
      return;
    }
    _failures = 0;
    _failed.removeAll(wanted);
    if (found.isNotEmpty) _onFound(found);
  }

  void _scheduleRetry() {
    if (_retry != null) return;
    final wait = retryAfter[_failures.clamp(0, retryAfter.length - 1)];
    _failures++;
    _retry = Timer(wait, () {
      _retry = null;
      final again = {..._failed};
      _failed.clear();
      unawaited(want(again));
    });
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
  }
}
