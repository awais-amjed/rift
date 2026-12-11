import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/central_dm_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../cubits/central_dm/central_dm_cubit.dart';
import '../../cubits/vault/vault_cubit.dart';
import 'search_catch_up.dart';
import 'search_catch_up_schedule.dart';
import 'search_catch_up_sources.dart';
import 'search_index.dart';

/// Opens the message search index with the vault's seed, once the vault is
/// open and again whenever the seed changes (a restore, a new vault), and
/// keeps it caught up with the servers from then on ([SearchCatchUpSchedule]).
/// A reset clears the index itself (`VaultCubit`). Nothing on the web.
class SearchListener extends StatefulWidget {
  final Widget child;

  const SearchListener({super.key, required this.child});

  @override
  State<SearchListener> createState() => _SearchListenerState();
}

class _SearchListenerState extends State<SearchListener> {
  late final SearchCatchUpSchedule _schedule;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    final session = context.read<SessionRepository>();
    final central = context.read<CentralDmCubit>();
    _schedule = SearchCatchUpSchedule(
      session: session,
      catchUp: SearchCatchUp(
        sources: AppCatchUpSources(
          session: session,
          vault: context.read<VaultCubit>(),
          central: CentralDmRepository(),
          myHandle: () => central.state.status == CentralDmStatus.ready
              ? central.state.myHandle
              : null,
        ),
      ),
    );
    unawaited(_follow(context.read<VaultCubit>().state.masterSeed));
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

  @override
  void dispose() {
    if (!kIsWeb) _schedule.stop();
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
