import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/stored_clip.dart';
import '../../../../../logic/cubits/clip_history/clip_history_cubit.dart';
import '../../../../../logic/cubits/vault/vault_cubit.dart';
import '../../../../../logic/services/conversation_time.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import 'clip_history_row.dart';

/// The clips this device keeps, newest first: in the Clips card in a call
/// and under the clipping settings. Reads them when it first shows, with the
/// seed they are sealed under; after that the list follows the library.
class ClipHistoryList extends StatefulWidget {
  /// What a press on a row does: the card closes itself first.
  final void Function(StoredClip clip) onOpen;

  const ClipHistoryList({super.key, required this.onOpen});

  @override
  State<ClipHistoryList> createState() => _ClipHistoryListState();
}

class _ClipHistoryListState extends State<ClipHistoryList> {
  @override
  void initState() {
    super.initState();
    final seed = context.read<VaultCubit>().state.masterSeed;
    if (seed != null) context.read<ClipHistoryCubit>().load(seed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return BlocBuilder<ClipHistoryCubit, ClipHistoryState>(
      builder: (context, state) {
        if (state.clips.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              state.loaded ? 'No clips yet.' : 'Loading…',
              style: AppText.secondary.copyWith(color: theme.textTertiary),
            ),
          );
        }
        final history = context.read<ClipHistoryCubit>();
        final now = DateTime.now();
        final children = <Widget>[];
        String? day;
        for (final clip in state.clips) {
          // Newest first, so a day's clips come together: a heading where
          // the day changes.
          final heading = formatDayHeading(clip.at, now);
          if (heading != day) {
            children.add(_DayHeading(heading, first: day == null));
            day = heading;
          }
          children.add(
            ClipHistoryRow(
              key: ValueKey(clip.id),
              clip: clip,
              onOpen: () => widget.onOpen(clip),
              onDelete: () => history.delete(clip.id),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: children,
        );
      },
    );
  }
}

/// Today, Yesterday or the date, over that day's clips.
class _DayHeading extends StatelessWidget {
  final String label;

  /// The list's own top inset is already above the first.
  final bool first;

  const _DayHeading(this.label, {required this.first});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(6, first ? 4 : 8, 6, 2),
      child: Text(
        label.toUpperCase(),
        style: AppText.sectionLabel.copyWith(
          color: context.theme.textQuaternary,
        ),
      ),
    );
  }
}
