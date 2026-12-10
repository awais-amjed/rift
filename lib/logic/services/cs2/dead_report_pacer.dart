import 'dead_signal.dart';

/// Lets one connection's CS2 report take effect at most once every [gap].
///
/// Any member can write on the call's data channel, and each report that
/// takes effect re-applies every remote track and rebuilds the roster at
/// every listener: a member sending them as fast as the channel carries
/// would load everyone in the call. Nobody dies or comes back more often
/// than this, so a real report never waits. One that comes sooner waits out
/// the rest of the gap, and a later one replaces it, so the last word always
/// arrives.
class DeadReportPacer {
  final Duration gap;

  DeadReportPacer({this.gap = const Duration(milliseconds: 250)});

  final Map<String, DateTime> _last = {};
  final Map<String, DeadReport> _waiting = {};

  /// Null when [report] takes effect now. Otherwise it waits: the time
  /// until [release], when it is the first to wait, or zero when one was
  /// already waiting, whose release is already due.
  Duration? admit(String identity, DeadReport report, DateTime now) {
    final last = _last[identity];
    if (last == null || now.difference(last) >= gap) {
      _last[identity] = now;
      _waiting.remove(identity);
      return null;
    }
    final already = _waiting.containsKey(identity);
    _waiting[identity] = report;
    return already ? Duration.zero : gap - now.difference(last);
  }

  /// The report that waited for [identity], to take effect now; null when
  /// none waits any more.
  DeadReport? release(String identity, DateTime now) {
    final report = _waiting.remove(identity);
    if (report != null) _last[identity] = now;
    return report;
  }

  /// [identity] left the call.
  void forget(String identity) {
    _last.remove(identity);
    _waiting.remove(identity);
  }

  void clear() {
    _last.clear();
    _waiting.clear();
  }
}
