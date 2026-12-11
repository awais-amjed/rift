import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/message_cache_slot.dart';
import '../../../../../data/classes/search_level.dart';
import '../../../../../data/repositories/session_repository.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/services/search/search_index.dart';
import '../../../../../logic/services/search/search_support.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../section_title.dart';
import 'widgets/search_clear_row.dart';
import 'widgets/search_level_row.dart';

/// Settings' message search: how much each conversation keeps, the space
/// it takes, a way to empty it, and the servers too old to search
/// (`docs/message-search/DESIGN.md`). Not on the web, which keeps no
/// history.
class SearchSection extends StatefulWidget {
  const SearchSection({super.key});

  @override
  State<SearchSection> createState() => _SearchSectionState();
}

class _SearchSectionState extends State<SearchSection> {
  SearchStats _stats = (bytes: 0, messages: 0, conversations: 0);
  List<String> _refusing = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Read when the tab opens and after each change; the download filling
  /// it up meanwhile is not followed.
  Future<void> _load() async {
    final servers = context.read<SessionRepository>().servers;
    final stats = await SearchIndex.instance.stats();
    final refusing = <String>[];
    for (final server in servers) {
      final scope = MessageCacheSlot.serverScope(server.supabaseUrl, server.id);
      if (await SearchSupport.instance.refuses(scope)) {
        refusing.add(server.name);
      }
    }
    if (!mounted) return;
    setState(() {
      _stats = stats;
      _refusing = refusing;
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
          const SectionTitle(label: 'Message search'),
          const SizedBox(height: 12),
          SearchLevelRow(
            level: context.select<AppCubit, SearchLevel>(
              (c) => c.state.searchLevel,
            ),
            stats: _stats,
            onChanged: context.read<AppCubit>().setSearchLevel,
          ),
          const SizedBox(height: 12),
          SearchClearRow(bytes: _stats.bytes, onClear: _clear),
          for (final name in _refusing) ...[
            const SizedBox(height: 12),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$name: ',
                    style: AppText.secondaryStrong.copyWith(
                      color: theme.textSecondary,
                    ),
                  ),
                  const TextSpan(
                    text: 'This server needs an update for search.',
                  ),
                ],
              ),
              style: AppText.secondary.copyWith(color: theme.textTertiary),
            ),
          ],
        ],
      ),
    );
  }
}
