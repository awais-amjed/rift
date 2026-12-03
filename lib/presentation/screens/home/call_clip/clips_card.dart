import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/call_shortcuts.dart';
import '../../../../data/classes/stored_clip.dart';
import '../../../../data/constants.dart';
import '../../../../logic/cubits/app/app_cubit.dart';
import '../../../../logic/cubits/clip_history/clip_history_cubit.dart';
import '../../../../logic/ptt/xdg_trigger.dart';
import '../../../../logic/services/call_clip/clip_notice_rules.dart';
import '../../../common/app_button.dart';
import '../../../common/app_switch.dart';
import '../../../common/confirm_dialog.dart';
import '../../../common/count_pill.dart';
import '../../../common/lane_scroll_view.dart';
import '../../../common/popover_surface.dart';
import '../../../common/row_delete_button.dart';
import '../../../theme/app_text.dart';
import '../../../theme/custom_colors.dart';
import '../../../theme/theme_context.dart';
import 'widgets/clip_history_list.dart';

/// The Clips card, opened from the call's control bar (`ClipsButton`): clip
/// the call without the shortcut, which not everybody has set, and the clips
/// this device keeps (CALLS.md, *Clipping a call*).
///
/// Laid out as the soundboard card is (owner's pick, Dec 3): the name and a
/// count, the one thing to do, then the list in a lane of its own. With
/// clipping off, the top is the setting's own switch rather than a button
/// that only says no, with the line the settings carry: the call is told.
/// Turning it on keeps nothing from before, by design.
class ClipsCard extends StatelessWidget {
  /// Clip the call, as the shortcut does. The button closes the card first,
  /// so the trim view opens over the call.
  final VoidCallback onClip;

  /// Open a kept clip in the trim view, the card closed first.
  final void Function(StoredClip clip) onOpen;

  const ClipsCard({super.key, required this.onClip, required this.onOpen});

  static const double width = 320;

  /// Round the card's parts, as the soundboard's.
  static const double _inset = 14;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final on = context.select<AppCubit, bool>((c) => c.state.clippingEnabled);
    final count = context.select<ClipHistoryCubit, int>(
      (c) => c.state.clips.length,
    );

    return PopoverSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The bin's own padding stands in for the inset on its side.
          Padding(
            padding: const EdgeInsets.fromLTRB(_inset, 8, 4, 4),
            child: Row(
              spacing: 8,
              children: [
                Text(
                  'CLIPS',
                  style: AppText.sectionLabel.copyWith(
                    color: theme.textTertiary,
                  ),
                ),
                if (count > 0) CountPill(count),
                const Spacer(),
                // The header keeps its height when the last clip, and the
                // bin with it, goes.
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: K.compactControlHeight,
                  ),
                  child: count > 0
                      ? RowDeleteButton(
                          tooltip: 'Delete all clips',
                          icon: Icons.delete_sweep_outlined,
                          onPressed: () => _deleteAll(context),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 12),
            child: on ? _clip(context) : _off(context),
          ),
          Divider(height: 1, color: theme.borderPrimary),
          Flexible(
            child: LaneScrollView(
              endMargin: PopoverSurface.thumbEnds,
              // A row's own inset (its glyph sits 6 in) makes up the rest of
              // the card's.
              padding: const EdgeInsets.fromLTRB(_inset - 6, 6, _inset - 6, 8),
              child: ClipHistoryList(
                onOpen: (clip) {
                  Navigator.of(context).pop();
                  onOpen(clip);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The button, with the shortcut that does the same on it, and the line
  /// saying what is kept and who knows.
  Widget _clip(BuildContext context) {
    final theme = context.theme;
    final seconds = context.select<AppCubit, int>((c) => c.state.clipSeconds);
    final keys = context.select<AppCubit, String?>((c) {
      final keys = c.state.callShortcuts[CallShortcut.clip];
      if (keys == null) return null;
      return shownShortcutKeys(
        keys,
        c.state.desktopCallShortcuts[CallShortcut.clip],
      );
    });
    final span = clipSpanText(seconds);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        AppButton(
          label: 'Clip the last $span',
          expanded: true,
          icon: const Icon(Icons.content_cut_rounded, size: K.iconButton),
          trailing: keys == null ? null : _KeysChip(keys),
          onPressed: () {
            Navigator.of(context).pop();
            onClip();
          },
        ),
        Row(
          spacing: 7,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: CustomColors.success,
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Text(
                'Keeping the last $span. The call can see that.',
                style: AppText.secondary.copyWith(color: theme.textTertiary),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Clipping off: the setting's switch, and what turning it on means.
  Widget _off(BuildContext context) {
    final theme = context.theme;
    final seconds = context.select<AppCubit, int>((c) => c.state.clipSeconds);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Clipping',
                style: AppText.row.copyWith(color: theme.textSecondary),
              ),
            ),
            AppSwitch(
              value: false,
              onChanged: context.read<AppCubit>().setClippingEnabled,
            ),
          ],
        ),
        Text(
          'Keeps the last ${clipSpanText(seconds)} of the call so you can '
          'save it. People in the call see that it is on.',
          style: AppText.secondary.copyWith(color: theme.textTertiary),
        ),
      ],
    );
  }

  Future<void> _deleteAll(BuildContext context) async {
    final history = context.read<ClipHistoryCubit>();
    final sure = await showConfirmDialog(
      context: context,
      title: 'Delete all clips?',
      message:
          'The clips kept on this device go for good. Clips you saved '
          'or put on a soundboard stay.',
      confirmLabel: 'Delete all',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
    );
    if (sure) await history.deleteAll();
  }
}

/// The clip shortcut, on the button it does the same as: where somebody
/// who clicks learns there is a key for it.
class _KeysChip extends StatelessWidget {
  final String keys;

  const _KeysChip(this.keys);

  @override
  Widget build(BuildContext context) {
    final ink = context.theme.onPrimary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(K.radiusRow),
      ),
      child: Text(keys, style: AppText.kbd.copyWith(color: ink)),
    );
  }
}
