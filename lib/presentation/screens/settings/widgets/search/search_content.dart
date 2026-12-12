import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/search_level.dart';
import '../../../../../data/repositories/session_repository.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/search_progress/search_progress_cubit.dart';
import '../../../../../logic/services/host_platform.dart';
import '../../../../../logic/services/search/backfill_progress.dart';
import '../../../../../logic/services/search/search_index.dart';
import '../../../../../logic/services/search/search_overview.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../section_divider.dart';
import '../section_title.dart';
import 'widgets/search_clear_row.dart';
import 'widgets/search_keep_control.dart';
import 'widgets/search_pause_section.dart';
import 'widgets/search_server_list.dart';
import 'widgets/search_status_line.dart';

/// Settings' Search tab: how much each conversation keeps, the space it
/// takes and a way to empty it, and where each server stands
/// (`docs/message-search/SETTINGS_TAB.md`), and what the background
/// download is doing ([SearchProgressCubit]). Not on the web, which keeps no
/// history.
class SearchContent extends StatefulWidget {
  const SearchContent({super.key});

  @override
  State<SearchContent> createState() => _SearchContentState();
}

class _SearchContentState extends State<SearchContent> {
  SearchStats _stats = (bytes: 0, messages: 0, conversations: 0);

  /// Null until the first read lands, so the tab never says there are no
  /// servers, or that search holds nothing, while it is still asking.
  List<SearchServerRow>? _rows;

  /// A read owed while the download puts pages: at most one every
  /// [_followEvery], however fast they land.
  Timer? _follow;
  static const _followEvery = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _follow?.cancel();
    super.dispose();
  }

  void _followDownload() {
    _follow ??= Timer(_followEvery, () {
      _follow = null;
      unawaited(_load());
    });
  }

  String? _nameOf(String serverId) {
    for (final row in _rows ?? const <SearchServerRow>[]) {
      if (row.server?.id == serverId) return row.server?.name;
    }
    return null;
  }

  /// Read when the tab opens, after each change, and as the download puts
  /// pages ([_followDownload]).
  Future<void> _load() async {
    final read = await SearchOverview.read(
      context.read<SessionRepository>().servers,
    );
    if (!mounted) return;
    setState(() {
      _stats = read.stats;
      _rows = read.rows;
    });
  }

  Future<void> _clear() async {
    await SearchIndex.instance.clearHistory();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    // The index is trimmed by `SearchListener`, which heard the change
    // first; the stats read after it.
    return MultiBlocListener(
      listeners: [
        BlocListener<AppCubit, AppState>(
          listenWhen: (before, after) =>
              before.searchLevel != after.searchLevel,
          listener: (_, _) => unawaited(_load()),
        ),
        BlocListener<SearchProgressCubit, BackfillProgress>(
          listenWhen: (before, after) =>
              before.pages != after.pages || before.passes != after.passes,
          listener: (_, _) => _followDownload(),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Rift keeps a sealed copy of your messages on this device so you '
            'can search them. What you search never leaves it.',
            style: AppText.body.copyWith(color: theme.textTertiary),
          ),
          const SizedBox(height: 24),
          const SectionTitle(label: 'Messages kept'),
          const SizedBox(height: 12),
          SearchKeepControl(
            level: context.select<AppCubit, SearchLevel>(
              (c) => c.state.searchLevel,
            ),
            stats: _stats,
            onChanged: context.read<AppCubit>().setSearchLevel,
          ),
          if (_rows case final rows?) ...[
            const SectionDivider(),
            const SectionTitle(label: 'On this device'),
            const SizedBox(height: 12),
            SearchClearRow(stats: _stats, onClear: _clear),
            const SizedBox(height: 12),
            BlocBuilder<SearchProgressCubit, BackfillProgress>(
              builder: (context, progress) =>
                  SearchStatusLine(progress: progress, nameOf: _nameOf),
            ),
            const SectionDivider(),
            BlocBuilder<AppCubit, AppState>(
              buildWhen: (before, after) =>
                  before.searchPausesInCalls != after.searchPausesInCalls ||
                  before.searchPausesInGames != after.searchPausesInGames ||
                  before.searchPausesOnMobileData !=
                      after.searchPausesOnMobileData,
              builder: (context, app) => SearchPauseSection(
                calls: app.searchPausesInCalls,
                games: app.searchPausesInGames,
                mobileData: app.searchPausesOnMobileData,
                isPhone: HostPlatform.isMobile,
                onChanged: context.read<AppCubit>().setSearchPauses,
              ),
            ),
            const SectionDivider(),
            BlocBuilder<SearchProgressCubit, BackfillProgress>(
              builder: (context, progress) =>
                  SearchServerList(rows: rows, progress: progress),
            ),
          ],
        ],
      ),
    );
  }
}
