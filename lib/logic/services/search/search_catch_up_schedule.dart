import 'dart:async';

import '../../../data/repositories/session_repository.dart';
import 'search_backfill.dart';
import 'search_catch_up.dart';

/// When [SearchCatchUp] runs: once the index is open, every ten minutes
/// after, for a server as it comes back in reach or is signed in on the list
/// (a new device lists the account's servers before each has signed in, and
/// one not signed in has nothing to ask with), and for
/// central as Rift DMs become ready (`docs/message-search/DESIGN.md`, *When
/// the app catches up*). Each catch-up is followed by the background
/// download's pass over the same server ([SearchBackfill], which keeps to
/// one an hour): it needs the catch-up's answer to whether the server can be
/// searched at all.
class SearchCatchUpSchedule {
  final SearchCatchUp _catchUp;
  final SearchBackfill _backfill;
  final SessionRepository _session;
  final Duration _every;

  SearchCatchUpSchedule({
    required SearchCatchUp catchUp,
    required SearchBackfill backfill,
    required SessionRepository session,
    Duration every = const Duration(minutes: 10),
  }) : _catchUp = catchUp,
       _backfill = backfill,
       _session = session,
       _every = every;

  Timer? _timer;
  StreamSubscription<void>? _listChanges;
  Set<String> _known = {};
  Set<String> _outOfReach = {};

  bool get running => _timer != null;

  void start() {
    if (running) return;
    _known = _signedIn();
    _outOfReach = {..._session.unreachable.value};
    _session.unreachable.addListener(_onReach);
    _listChanges = _session.changes.listen((_) => _onList());
    _timer = Timer.periodic(_every, (_) => unawaited(everything()));
    _backfill.start();
    unawaited(everything());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_listChanges?.cancel());
    _listChanges = null;
    _session.unreachable.removeListener(_onReach);
    _backfill.stop();
  }

  /// Every server, one after another, then central.
  Future<void> everything() async {
    for (final server in [..._session.servers]) {
      await _server(server.id);
    }
    await _central();
  }

  /// The download over every server in reach and central again, with no
  /// catch-up first: after a level change, what the last catch-ups found
  /// still stands, and the download itself skips what was not supported.
  void downloadAgain() {
    final away = _session.unreachable.value;
    for (final server in [..._session.servers]) {
      if (!away.contains(server.id)) unawaited(_backfill.server(server.id));
    }
    unawaited(_backfill.central());
  }

  /// Rift DMs signed in and ready.
  void centralReady() => unawaited(_central());

  /// The download only after a catch-up that went through: one that
  /// failed found the server out of reach, or refusing.
  Future<void> _server(String id) async {
    if (await _catchUp.server(id)) unawaited(_backfill.server(id));
  }

  Future<void> _central() async {
    if (await _catchUp.central()) unawaited(_backfill.central());
  }

  void _onReach() {
    final now = _session.unreachable.value;
    for (final id in _outOfReach.difference(now)) {
      unawaited(_server(id));
    }
    _outOfReach = {...now};
  }

  /// The servers on the list that a catch-up can ask (`AppSearchSources`).
  Set<String> _signedIn() => {
    for (final s in _session.servers)
      if (s.user != null) s.id,
  };

  void _onList() {
    final ids = _signedIn();
    for (final id in ids.difference(_known)) {
      unawaited(_server(id));
    }
    _known = ids;
  }
}
