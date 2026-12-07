import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/call_shortcuts.dart';
import '../../../../../logic/services/host_platform.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../section_title.dart';
import 'call_shortcut_row.dart';
import 'key_access_notice.dart';

/// Keys for mute, deafen, leave and clip, heard from anywhere on Windows,
/// Linux and macOS ([HostPlatform.hearsShortcutsAnywhere]), on a Mac once
/// Input Monitoring is allowed. Desktop only
/// ([HostPlatform.isDesktop]) — see [CallShortcutListener].
class CallShortcutsSection extends StatelessWidget {
  final CallShortcuts shortcuts;

  /// The actions whose keys the Linux desktop holds, as it describes them
  /// (`AppState.desktopCallShortcuts`).
  final Map<CallShortcut, String> desktopActions;

  /// Whether the runner's hook may hear other apps
  /// (`AppState.keyHookAllowed`): false only on a Mac without Input
  /// Monitoring.
  final bool hookAllowed;

  const CallShortcutsSection({
    super.key,
    required this.shortcuts,
    this.desktopActions = const {},
    this.hookAllowed = true,
  });

  /// The rows shown here: clipping only where calls can be clipped
  /// ([HostPlatform.clipsCalls]).
  static List<CallShortcut> get shownActions => [
    for (final action in CallShortcut.values)
      if (action != CallShortcut.clip || HostPlatform.clipsCalls) action,
  ];

  @override
  Widget build(BuildContext context) {
    final shown = shownActions;
    final hint = AppText.secondary.copyWith(color: context.theme.textTertiary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionTitle(label: 'Shortcuts'),
        const SizedBox(height: 4),
        if (!hookAllowed && HostPlatform.hookNeedsPermission)
          const KeyAccessNotice(
            message:
                'These work only while Rift is in front. To use them in '
                'other apps, allow Rift under Input Monitoring, then '
                'restart Rift.',
          )
        else
          Text(
            HostPlatform.hearsShortcutsAnywhere
                ? 'These work from anywhere, even with Rift in the background.'
                : 'These work while Rift is in front.',
            style: hint,
          ),
        // The desktop's dialog, the first time a key is given to it.
        if (!kIsWeb && Platform.isLinux)
          Text('Your computer may ask you to allow them.', style: hint),
        const SizedBox(height: 12),
        for (final action in shown) ...[
          if (action != shown.first) const SizedBox(height: 12),
          CallShortcutRow(
            action: action,
            keys: shortcuts[action],
            desktopKey: desktopActions[action],
          ),
        ],
      ],
    );
  }
}
