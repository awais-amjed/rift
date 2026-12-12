import 'package:equatable/equatable.dart';

import 'backfill_holds.dart';

/// What the background download is doing, as settings says it.
enum BackfillActivity {
  /// Nothing queued.
  idle,

  /// Asking a server, or about to.
  working,

  /// Waiting out a call, a game, or a phone's data or battery
  /// ([BackfillProgress.hold]).
  holding,

  /// A job was refused, and everything waits before asking again
  /// ([BackfillProgress.refusedKey]).
  retrying,
}

/// How far one whole pass over a server, or over central, has got: the
/// channels and DMs it has finished, of those it lists.
class PassProgress extends Equatable {
  final int done;
  final int total;

  const PassProgress({required this.done, required this.total});

  bool get finished => done >= total;

  @override
  List<Object?> get props => [done, total];
}

/// The download's progress since Rift started, reported by `SearchBackfill`
/// as it goes (`docs/message-search/SETTINGS_TAB.md`, *Download progress*).
/// Kept in memory only: a server no pass has reached this run has no entry
/// in [passes].
class BackfillProgress extends Equatable {
  final BackfillActivity activity;

  /// What holds it, while [activity] is holding.
  final BackfillHold? hold;

  /// The pass running now ([serverKey] or [centralKey]); null while the job
  /// is a conversation's new messages or keys rather than a pass.
  final String? passKey;

  /// The pass that was refused, while [activity] is retrying; null when the
  /// refused job was not a pass.
  final String? refusedKey;

  /// Each pass's reach, by [serverKey] or [centralKey].
  final Map<String, PassProgress> passes;

  /// Passes let go after their refusals, until they run again: settings
  /// says the download stopped short.
  final Set<String> stopped;

  /// Pages put into the index so far: it moves as messages land, so the
  /// counts settings shows can be read again.
  final int pages;

  const BackfillProgress({
    this.activity = BackfillActivity.idle,
    this.hold,
    this.passKey,
    this.refusedKey,
    this.passes = const {},
    this.stopped = const {},
    this.pages = 0,
  });

  static const _server = 'server:';
  static String serverKey(String serverId) => '$_server$serverId';

  /// The server a [serverKey] names; null for [centralKey].
  static String? serverIdOf(String key) =>
      key.startsWith(_server) ? key.substring(_server.length) : null;
  static const centralKey = 'central';

  BackfillProgress copyWith({
    BackfillActivity? activity,
    BackfillHold? hold,
    bool clearHold = false,
    String? passKey,
    bool clearPassKey = false,
    String? refusedKey,
    bool clearRefusedKey = false,
    Map<String, PassProgress>? passes,
    Set<String>? stopped,
    int? pages,
  }) => BackfillProgress(
    activity: activity ?? this.activity,
    hold: clearHold ? null : hold ?? this.hold,
    passKey: clearPassKey ? null : passKey ?? this.passKey,
    refusedKey: clearRefusedKey ? null : refusedKey ?? this.refusedKey,
    passes: passes ?? this.passes,
    stopped: stopped ?? this.stopped,
    pages: pages ?? this.pages,
  );

  @override
  List<Object?> get props => [
    activity,
    hold,
    passKey,
    refusedKey,
    passes,
    stopped,
    pages,
  ];
}
