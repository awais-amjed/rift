import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/central_dm_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../cubits/app/app_cubit.dart';
import '../../cubits/central_dm/central_dm_cubit.dart';
import '../../cubits/livekit/livekit_cubit.dart';
import '../../cubits/running_game/running_game_cubit.dart';
import '../../cubits/search_progress/search_progress_cubit.dart';
import '../../cubits/vault/vault_cubit.dart';
import 'backfill_holds.dart';
import 'search_backfill.dart';
import 'search_catch_up.dart';
import 'search_catch_up_schedule.dart';
import 'search_index.dart';
import 'search_sources.dart';

/// Opens the message search index with the vault's seed, once the vault is
/// open and again whenever the seed changes (a restore, a new vault), and
/// keeps it caught up with the servers from then on ([SearchCatchUpSchedule]),
/// with older messages downloaded beside that ([SearchBackfill]). A reset
/// clears the index itself (`VaultCubit`). It hands the index the person's
/// level (`AppState.searchLevel`) and downloads again when it changes, and
/// starts over after settings' "Clear search history". Nothing on the web.
class SearchListener extends StatefulWidget {
  final Widget child;

  const SearchListener({super.key, required this.child});

  @override
  State<SearchListener> createState() => _SearchListenerState();
}

class _SearchListenerState extends State<SearchListener> {
  late final SearchCatchUpSchedule _schedule;
  late final RunningGameCubit _games = context.read<RunningGameCubit>();

  /// Whether the download holds the game watcher, so it can wait out a game.
  bool _watchingGames = false;

  StreamSubscription<void>? _cleared;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    final session = context.read<SessionRepository>();
    final central = context.read<CentralDmCubit>();
    final call = context.read<LiveKitCubit>();
    final sources = AppSearchSources(
      session: session,
      vault: context.read<VaultCubit>(),
      central: CentralDmRepository(),
      myHandle: () => central.state.status == CentralDmStatus.ready
          ? central.state.myHandle
          : null,
    );
    final holds = BackfillHolds(
      inCall: () => call.state.inCall,
      gameRunning: () => _games.state.game != null,
    );
    _schedule = SearchCatchUpSchedule(
      session: session,
      catchUp: SearchCatchUp(sources: sources),
      backfill: SearchBackfill(
        sources: sources,
        holding: holds.now,
        onWorking: _watchGames,
        onProgress: context.read<SearchProgressCubit>().report,
      ),
    );
    // Before the index opens, which applies it (`SearchStore.applyLevel`).
    SearchIndex.instance.keep = context.read<AppCubit>().state.searchLevel.keep;
    _cleared = SearchIndex.instance.cleared.listen((_) {
      if (mounted && _schedule.running) unawaited(_schedule.everything());
    });
    unawaited(_follow(context.read<VaultCubit>().state.masterSeed));
  }

  Future<void> _levelChanged(int? keep) async {
    await SearchIndex.instance.setLevel(keep);
    if (mounted && _schedule.running) _schedule.downloadAgain();
  }

  Future<void> _follow(String? seed) async {
    if (seed == null) {
      _schedule.stop();
      return;
    }
    await SearchIndex.instance.adopt(seed);
    if (!mounted) return;
    // Started once; a new seed's index is caught up from scratch.
    if (_schedule.running) {
      unawaited(_schedule.everything());
    } else {
      _schedule.start();
    }
  }

  /// RunningGameCubit looks only while something holds it (a call, the
  /// activity status), and the download needs to know about a game too.
  void _watchGames(bool working) {
    if (working == _watchingGames || !mounted) return;
    _watchingGames = working;
    working ? _games.hold() : _games.release();
  }

  @override
  void dispose() {
    if (!kIsWeb) _schedule.stop();
    unawaited(_cleared?.cancel());
    if (_watchingGames) _games.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return widget.child;
    return MultiBlocListener(
      listeners: [
        BlocListener<VaultCubit, VaultState>(
          listenWhen: (before, after) => before.masterSeed != after.masterSeed,
          listener: (_, state) => unawaited(_follow(state.masterSeed)),
        ),
        BlocListener<AppCubit, AppState>(
          listenWhen: (before, after) =>
              before.searchLevel != after.searchLevel,
          listener: (_, state) =>
              unawaited(_levelChanged(state.searchLevel.keep)),
        ),
        BlocListener<CentralDmCubit, CentralDmState>(
          listenWhen: (before, after) =>
              before.status != after.status &&
              after.status == CentralDmStatus.ready,
          listener: (_, _) {
            if (_schedule.running) _schedule.centralReady();
          },
        ),
      ],
      child: widget.child,
    );
  }
}
