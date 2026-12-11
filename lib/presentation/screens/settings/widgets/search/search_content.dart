import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/search_level.dart';
import '../../../../../data/repositories/session_repository.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/services/search/search_index.dart';
import '../../../../../logic/services/search/search_overview.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../section_divider.dart';
import '../section_title.dart';
import 'widgets/search_clear_row.dart';
import 'widgets/search_keep_control.dart';
import 'widgets/search_server_list.dart';

/// Settings' Search tab: how much each conversation keeps, the space it
/// takes and a way to empty it, and where each server stands
/// (`docs/message-search/SETTINGS_TAB.md`). Not on the web, which keeps no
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

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Read when the tab opens and after each change; the download filling
  /// it up meanwhile is not followed.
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
    return BlocListener<AppCubit, AppState>(
      listenWhen: (before, after) => before.searchLevel != after.searchLevel,
      listener: (_, _) => unawaited(_load()),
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
          const SizedBox(height: 4),
          Text(
            'For each conversation, newest first. Older ones are dropped.',
            style: AppText.secondary.copyWith(color: theme.textTertiary),
          ),
          const SizedBox(height: 14),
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
            const SectionDivider(),
            SearchServerList(rows: rows),
          ],
        ],
      ),
    );
  }
}
