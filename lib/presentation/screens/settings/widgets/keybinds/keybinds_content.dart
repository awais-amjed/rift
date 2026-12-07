import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/services/host_platform.dart';
import '../section_divider.dart';
import 'call_shortcuts_section.dart';
import 'push_to_talk_section.dart';

/// Settings' Keybinds tab: push-to-talk, and the keys for mute and deafen.
/// Desktop only ([SettingsTab.available]), push-to-talk where
/// [HostPlatform.hasPushToTalk].
class KeybindsContent extends StatelessWidget {
  const KeybindsContent({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AppCubit, AppState>(
      builder: (context, appState) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (HostPlatform.hasPushToTalk) ...[
              PushToTalkSection(appState: appState),
              const SectionDivider(),
            ],
            CallShortcutsSection(
              shortcuts: appState.callShortcuts,
              desktopActions: appState.desktopCallShortcuts,
              hookAllowed: appState.keyHookAllowed,
            ),
          ],
        );
      },
    );
  }
}
