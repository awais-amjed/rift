import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/constants.dart';
import '../../../../data/enums/sensitive_content_mode.dart';
import '../../../../logic/cubits/app/app_cubit.dart';
import '../../../../logic/services/host_platform.dart';
import '../../../../logic/services/linux_desktop_entry.dart';
import '../../../../logic/services/login_launch/login_launch.dart';
import '../../../../logic/services/running_games.dart';
import '../../../common/app_menu/app_menu_row.dart';
import '../../../common/segmented_control.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';
import 'general/startup_section.dart';
import 'section_divider.dart';
import 'section_title.dart';
import 'setting_toggle_row.dart';

/// Settings' General tab: how the app behaves, as opposed to what it looks
/// like (Appearance) or how it sounds (Voice & audio).
///
/// Everything here is this device's own and reaches no server, but for the
/// activity status, which is what it is for. Which version this is and its
/// updates are About's, and a bug report is Help's.
class GeneralContent extends StatelessWidget {
  const GeneralContent({super.key});

  @override
  Widget build(BuildContext context) {
    // Most-reached first; the switches that fix one machine's trouble last.
    final sections = <Widget>[
      if (LoginLaunch.supported) const StartupSection(),
      const _SensitiveContent(),
      _titled(
        'Link previews',
        SettingToggleRow(
          title: 'Preview links you send',
          description:
              'When you paste a link, this device fetches the page once and '
              'sends its title and picture inside the encrypted message. '
              'Nobody reading it ever touches the site.',
          value: context.select<AppCubit, bool>(
            (c) => c.state.linkPreviewsEnabled,
          ),
          onChanged: (v) => context.read<AppCubit>().setLinkPreviewsEnabled(v),
        ),
      ),
      _titled(
        'Voice channels',
        SettingToggleRow(
          title: 'Ask before switching voice channels',
          description:
              'Clicking another voice channel while you are in a call asks '
              'first, so a stray press does not leave the call.',
          value: context.select<AppCubit, bool>(
            (c) => c.state.askBeforeVoiceSwitch,
          ),
          onChanged: context.read<AppCubit>().setAskBeforeVoiceSwitch,
        ),
      ),
      _titled(
        'Streams',
        SettingToggleRow(
          title: 'Detailed stream stats',
          description:
              'Shows bitrate, ping, jitter, packet loss and codec over a '
              'stream you are watching. The resolution and frame rate are '
              'always shown beside the sharer\'s name.',
          value: context.select<AppCubit, bool>((c) => c.state.showStreamStats),
          onChanged: (v) => context.read<AppCubit>().setShowStreamStats(v),
        ),
      ),
      // Only where Rift can tell a game is running (#23).
      if (RunningGames.supported)
        _titled(
          'Activity',
          SettingToggleRow(
            title: "Show what I'm playing",
            description:
                'Shown to members of your servers. The servers can see it too.',
            value: context.select<AppCubit, bool>((c) => c.state.showPlaying),
            onChanged: context.read<AppCubit>().setShowPlaying,
          ),
        ),
      // Only where there is a title bar to show it in.
      if (HostPlatform.drawsOwnWindowChrome)
        _titled(
          'Connection',
          SettingToggleRow(
            title: 'Show "No internet" in the title bar',
            description:
                'Turn this off if it shows while your internet works. A '
                "server that can't be reached is still shown.",
            value: context.select<AppCubit, bool>(
              (c) => c.state.showOfflineChip,
            ),
            onChanged: context.read<AppCubit>().setShowOfflineChip,
          ),
        ),
      if (HostPlatform.capturesShareOnGpu)
        _titled(
          'Screen sharing',
          SettingToggleRow(
            title: 'Capture the screen on the GPU',
            description:
                'Keeps your game smoother while you share. Turn it off if a '
                'share looks wrong, then start it again.',
            value: context.select<AppCubit, bool>(
              (c) => c.state.gpuScreenCapture,
            ),
            onChanged: context.read<AppCubit>().setGpuScreenCapture,
          ),
        ),
      // A Linux folder copy; the AppImage keeps its entry by itself.
      if (LinuxDesktopEntry.offersToAdd) _titled('Desktop', const AppMenuRow()),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, section) in sections.indexed) ...[
          if (i > 0) const SectionDivider(),
          section,
        ],
      ],
    );
  }

  /// A titled section holding one row.
  static Widget _titled(String title, Widget row) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(label: title),
      const SizedBox(height: 12),
      row,
    ],
  );
}

/// What a flagged picture, video or message does: shown, blurred, or hidden.
class _SensitiveContent extends StatelessWidget {
  const _SensitiveContent();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle(label: 'Sensitive content'),
        const SizedBox(height: 4),
        Text(
          'Pictures, videos and messages are checked on this device after they are '
          'decrypted — nothing leaves it. Blur covers what is flagged until '
          'you press it; Hide keeps it covered.',
          style: AppText.secondary.copyWith(color: context.theme.textTertiary),
        ),
        const SizedBox(height: 12),
        // A ceiling, not a width. Three segments spread across a desktop
        // settings pane read as a lost control, but a fixed 360 is wider than
        // a small phone's whole content column and overflowed it.
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: K.settingsChoiceWidth),
          child: SegmentedControl<SensitiveContentMode>(
            value: context.select<AppCubit, SensitiveContentMode>(
              (c) => c.state.sensitiveContentMode,
            ),
            onChanged: (mode) =>
                context.read<AppCubit>().setSensitiveContentMode(mode),
            options: [
              for (final mode in SensitiveContentMode.values)
                SegmentOption(value: mode, label: mode.label),
            ],
          ),
        ),
      ],
    );
  }
}
