import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../common/app_switch.dart';
import '../../../../common/soundboard_volume_control.dart';
import '../../../../common/volume_readout.dart';
import '../../../../common/volume_slider.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// How loud everybody else's clips are **here**.
///
/// At the foot of the picker rather than buried in settings, because the
/// moment somebody wants this is the moment a clip has just gone off. Nothing
/// it changes is sent anywhere: a press is played locally by each listener,
/// so this is the whole of the decision.
///
/// On a pointer platform it is one row: the switch on the left, a short
/// slider on the right. Under the wide grid of clips a slider across the
/// whole card was the largest thing on it.
class SoundboardListenerControls extends StatelessWidget {
  /// Under a thumb, in a sheet: the row gets the height a finger needs and
  /// the label the size the rest of the sheet is set at.
  final bool compact;

  const SoundboardListenerControls({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final muted = context.select<AppCubit, bool>(
      (cubit) => cubit.state.soundboardMuted,
    );
    if (!compact) return _row(context, muted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Mute everyone else',
                style: (compact ? AppText.input : AppText.row).copyWith(
                  color: theme.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            AppSwitch(
              value: muted,
              onChanged: context.read<AppCubit>().setSoundboardMuted,
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          compact
              ? 'Their clips stop playing here. Yours still do.'
              : 'Their clips stop playing here. Yours still do, and the '
                    'room still hears them.',
          style: AppText.rowQuiet.copyWith(color: theme.textQuaternary),
        ),
        const SizedBox(height: 6),
        const SoundboardVolumeControl(),
      ],
    );
  }

  Widget _row(BuildContext context, bool muted) {
    final theme = context.theme;
    final volume = context.select<AppCubit, double>(
      (cubit) => cubit.state.soundboardVolume,
    );
    final app = context.read<AppCubit>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // The label gives way first, to an ellipsis, where the text is
            // set larger: the slider keeps its width at the right.
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      'Mute everyone else',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.row.copyWith(color: theme.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  AppSwitch(value: muted, onChanged: app.setSoundboardMuted),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(
              Icons.volume_up_rounded,
              size: K.iconRow,
              color: theme.textTertiary,
            ),
            SizedBox(
              width: 140,
              child: VolumeSlider(
                value: volume,
                onChanged: app.setSoundboardVolume,
              ),
            ),
            VolumeReadout(
              value: volume,
              style: AppText.chip,
              onChanged: app.setSoundboardVolume,
            ),
          ],
        ),
        const SizedBox(height: 4),
        // The volume stays live while everyone else is muted: your own
        // clips still play, at this volume (`SoundboardVolumeControl`).
        Text(
          muted
              ? 'Only your own clips play now, at this volume.'
              : 'Their clips stop playing here. Yours still do, and the '
                    'room still hears them.',
          style: AppText.rowQuiet.copyWith(color: theme.textQuaternary),
        ),
      ],
    );
  }
}
