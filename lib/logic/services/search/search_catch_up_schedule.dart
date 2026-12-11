import 'dart:async';

import '../../../data/repositories/session_repository.dart';
import 'search_catch_up.dart';

/// When [SearchCatchUp] runs: once the index is open, every ten minutes
/// after, for a server as it comes back in reach or joins the list, and for
/// central as Rift DMs become ready (`docs/message-search/DESIGN.md`, *When
/// the app catches up*).
class SearchCatchUpSchedule {
  final SearchCatchUp _catchUp;
  final SessionRepository _session;
  final Duration _every;

  SearchCatchUpSchedule({
    required SearchCatchUp catchUp,
    required SessionRepository session,
    Duration every = const Duration(minutes: 10),
  }) : _catchUp = catchUp,
       _session = session,
       _every = every;

  Timer? _timer;
  StreamSubscription<void>? _listChanges;
  Set<String> _known = {};
  Set<String> _outOfReach = {};

  bool get running => _timer != null;

  void start() {
    if (running) return;
    _known = {for (final s in _session.servers) s.id};
    _outOfReach = {..._session.unreachable.value};
    _session.unreachable.addListener(_onReach);
    _listChanges = _session.changes.listen((_) => _onList());
    _timer = Timer.periodic(_every, (_) => unawaited(everything()));
    unawaited(everything());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_listChanges?.cancel());
    _listChanges = null;
    _session.unreachable.removeListener(_onReach);
  }

  /// Every server, one after another, then central.
  Future<void> everything() async {
    for (final server in [..._session.servers]) {
      await _catchUp.server(server.id);
    }
    await _catchUp.central();
  }

  /// Rift DMs signed in and ready.
  void centralReady() => unawaited(_catchUp.central());

  void _onReach() {
    final now = _session.unreachable.value;
    for (final id in _outOfReach.difference(now)) {
      unawaited(_catchUp.server(id));
    }
    _outOfReach = {...now};
  }

  void _onList() {
    final ids = {for (final s in _session.servers) s.id};
    for (final id in ids.difference(_known)) {
      unawaited(_catchUp.server(id));
    }
    _known = ids;
  }
}
