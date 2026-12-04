import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                "Mute others' clips",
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
        if (compact) ...[
          const SizedBox(height: 2),
          _hint(theme),
          const SizedBox(height: 6),
          const SoundboardVolumeControl(),
        ] else ...[
          const SizedBox(height: 8),
          _volumeRow(context),
          const SizedBox(height: 8),
          _hint(theme),
        ],
      ],
    );
  }

  Text _hint(ThemeState theme) => Text(
    'Only for you. Your own clips still play.',
    style: AppText.rowQuiet.copyWith(color: theme.textQuaternary),
  );

  /// The card's volume: one line, a speaker, the slider and its figure.
  /// Settings and the phone's sheet keep the labelled control
  /// ([SoundboardVolumeControl]); here a row of its own under the switch is
  /// enough to say what it is.
  Widget _volumeRow(BuildContext context) {
    final theme = context.theme;
    final volume = context.select<AppCubit, double>(
      (cubit) => cubit.state.soundboardVolume,
    );
    final app = context.read<AppCubit>();
    return Row(
      spacing: 6,
      children: [
        Icon(
          Icons.volume_up_rounded,
          size: K.iconRow,
          color: theme.textTertiary,
        ),
        Expanded(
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
    );
  }
}
