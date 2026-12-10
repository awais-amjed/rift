import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/dead_player_settings.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../common/context_menu/context_menu_item.dart';
import '../../../../common/context_menu/context_menu_panel.dart';
import '../../../../common/context_menu/context_menu_submenu_item.dart';
import '../../../../theme/theme_context.dart';
import '../../../settings/widgets/activity/cs2/dead_choice.dart';
import '../../../settings/widgets/voice_audio/volume_row.dart';
import 'person_dead_hearing_control.dart';

/// "CS2 ›" at the foot of a person's right-click menu (#27), saying what
/// it is on; the submenu's heading says the rest ("When dead in CS2"), as a
/// longer row was cut off. A submenu, like "Move to", so the four choices and
/// a slider do not crowd the menu itself.
///
/// Shown only while this computer tells the call when you die, as you mute
/// others for dying only if they can do the same to you (`deadVolume`), and
/// only for someone whose Rift tells the call too (`reportsCs2`): for
/// anyone else the choice does nothing.
class PersonDeadHearingMenuItem extends StatelessWidget {
  final String userId;

  const PersonDeadHearingMenuItem({super.key, required this.userId});

  @override
  Widget build(BuildContext context) {
    final settings = context.select<AppCubit, DeadPlayerSettings>(
      (app) => app.state.deadPlayers,
    );
    final theyReport = context.select<LiveKitCubit, bool>(
      (call) => call.state.reportsCs2(userId),
    );
    if (!settings.report || !theyReport) return const SizedBox.shrink();
    // Read here, not in the builder: in a sheet this row is gone by the time
    // its submenu is built in its place.
    final app = context.read<AppCubit>();
    final theme = context.read<ThemeCubit>();
    return ContextMenuSubmenuItem(
      icon: Icons.sports_esports_outlined,
      label: 'CS2',
      value: PersonDeadHearingMenu.valueOf(settings, userId),
      // A submenu is its own overlay entry, outside this tree.
      submenuBuilder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider.value(value: app),
          BlocProvider.value(value: theme),
        ],
        child: PersonDeadHearingMenu(userId: userId),
      ),
    );
  }
}

/// The submenu: Default (Settings' choice), Normal, Lower with how far, or
/// Mute. A pick leaves it open, so Lower's slider can follow.
class PersonDeadHearingMenu extends StatelessWidget {
  final String userId;

  const PersonDeadHearingMenu({super.key, required this.userId});

  /// What the menu row shows: "Default", or their own choice, with the
  /// percent for Lower.
  static String valueOf(DeadPlayerSettings settings, String userId) {
    final choice = settings.choiceFor(userId);
    if (choice == null) return 'Default';
    final label = DeadChoice.labelOf(choice.hearing);
    return choice.hearing == DeadHearing.lower
        ? '$label ${choice.percent}%'
        : label;
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.select<AppCubit, DeadPlayerSettings>(
      (app) => app.state.deadPlayers,
    );
    final app = context.read<AppCubit>();
    final choice = settings.choiceFor(userId);
    final theme = context.theme;

    Widget tick(bool on) => SizedBox(
      width: 16,
      height: 16,
      child: on
          ? Icon(
              Icons.check_rounded,
              size: K.iconRow,
              color: theme.accentBright,
            )
          : null,
    );

    return ContextMenuPanel(
      heading: 'When dead in CS2',
      caption: 'Default follows Settings.',
      children: [
        ContextMenuItem(
          label: 'Default',
          onTap: () => PersonDeadHearingControl.pick(app, userId, null),
          trailing: tick(choice == null),
        ),
        for (final hearing in DeadHearing.values) ...[
          ContextMenuItem(
            label: DeadChoice.labelOf(hearing),
            onTap: () => PersonDeadHearingControl.pick(app, userId, hearing),
            trailing: tick(choice?.hearing == hearing),
          ),
          if (hearing == DeadHearing.lower &&
              choice?.hearing == DeadHearing.lower)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: VolumeRow(
                value: choice!.percent / 100,
                max: 1.0,
                onChanged: (volume) =>
                    PersonDeadHearingControl.lowerTo(app, userId, volume),
              ),
            ),
        ],
      ],
    );
  }
}
