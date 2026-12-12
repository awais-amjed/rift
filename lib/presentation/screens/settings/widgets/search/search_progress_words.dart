import '../../../../../logic/services/search/backfill_holds.dart';
import '../../../../../logic/services/search/backfill_progress.dart';

/// How the status line looks: its icon and colour.
enum SearchStatusTone { working, paused, refused, done, notStarted }

typedef SearchStatusWords = ({
  SearchStatusTone tone,
  String title,
  String line,
});

/// What a server's row says the download is doing there.
enum SearchRowActivity { downloading, paused, retrying }

/// The Search tab's words for the background download's progress
/// ([BackfillProgress]): the status line, and each server row's reach.
/// Rows are named by [BackfillProgress.serverKey], or
/// [BackfillProgress.centralKey] for Rift DMs.
abstract final class SearchProgressWords {
  static SearchStatusWords status(
    BackfillProgress p, {
    required String? Function(String serverId) nameOf,
  }) => switch (p.activity) {
    BackfillActivity.working => (
      tone: SearchStatusTone.working,
      title: p.passKey != null
          ? 'Downloading older messages'
          : 'Downloading new messages',
      line: 'One server at a time, a little at a time.',
    ),
    BackfillActivity.holding => _held(p.hold),
    BackfillActivity.retrying => (
      tone: SearchStatusTone.refused,
      title: "${_refused(p.refusedKey, nameOf)} didn't answer",
      line: 'Trying again shortly.',
    ),
    // A pass refused too often is let go for the hour.
    BackfillActivity.idle
        when p.stopped.isNotEmpty || p.passes.values.any((r) => !r.finished) =>
      (
        tone: SearchStatusTone.refused,
        title: 'Stopped for now',
        line: 'It tries again within the hour.',
      ),
    BackfillActivity.idle when p.passes.isEmpty => (
      tone: SearchStatusTone.notStarted,
      title: 'Not started yet',
      line: 'It starts once Rift reaches your servers.',
    ),
    BackfillActivity.idle => (
      tone: SearchStatusTone.done,
      title: 'Up to date',
      line: 'New messages are kept as they arrive.',
    ),
  };

  /// What follows a row's message count, or null for nothing: its pass's
  /// reach, or that it waits while another server is read. [dms] for the
  /// Rift DMs row, which has no channels.
  static String? reach(BackfillProgress p, String key, {required bool dms}) {
    final pass = p.passes[key];
    if (pass == null) {
      // The server being read, or retried, has no reach until its pass
      // lists what it has.
      final waits =
          p.activity != BackfillActivity.idle &&
          p.passKey != key &&
          p.refusedKey != key;
      return waits ? 'waiting its turn' : null;
    }
    final total = pass.total;
    if (total == 0) return null;
    final noun = switch ((dms, total == 1)) {
      (true, true) => 'DM',
      (true, false) => 'DMs',
      (false, true) => 'channel or DM',
      (false, false) => 'channels and DMs',
    };
    if (pass.finished && total > 1) return 'all $total $noun';
    return '${pass.done} of $total $noun';
  }

  static SearchRowActivity? activityOf(BackfillProgress p, String key) {
    if (p.activity == BackfillActivity.retrying && p.refusedKey == key) {
      return SearchRowActivity.retrying;
    }
    if (p.passKey != key) return null;
    return switch (p.activity) {
      BackfillActivity.working => SearchRowActivity.downloading,
      BackfillActivity.holding => SearchRowActivity.paused,
      _ => null,
    };
  }

  /// How far the pass under way at [key] is, 0 to 1; null for any other.
  static double? bar(BackfillProgress p, String key) {
    final pass = p.passes[key];
    if (pass == null || pass.total == 0 || pass.finished) return null;
    if (p.passKey != key && p.refusedKey != key) return null;
    return pass.done / pass.total;
  }

  static SearchStatusWords _held(BackfillHold? hold) {
    final (title, line) = switch (hold) {
      BackfillHold.call => (
        "Paused while you're in a call",
        'It carries on when the call ends.',
      ),
      BackfillHold.game => (
        'Paused while a game is running',
        'It carries on when the game closes.',
      ),
      BackfillHold.meteredData => (
        'Paused on mobile data',
        'It carries on over Wi-Fi.',
      ),
      BackfillHold.lowBattery => (
        'Paused, battery low',
        'It carries on when charging or above '
            '${BackfillHolds.lowBattery}%.',
      ),
      null => ('Paused', 'It carries on shortly.'),
    };
    return (tone: SearchStatusTone.paused, title: title, line: line);
  }

  static String _refused(
    String? key,
    String? Function(String serverId) nameOf,
  ) {
    if (key == BackfillProgress.centralKey) return "Rift's account service";
    final id = key == null ? null : BackfillProgress.serverIdOf(key);
    return (id == null ? null : nameOf(id)) ?? 'A server';
  }
}
