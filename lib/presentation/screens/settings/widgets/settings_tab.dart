import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../logic/services/cs2/cs2_config.dart';
import '../../../../logic/services/host_platform.dart';
import '../../../../logic/services/running_games.dart';

/// The settings screen's tabs, in the order the sidebar lists them.
enum SettingsTab {
  general,
  appearance,
  voiceAndAudio,
  clips,
  activity,
  search,
  keybinds,
  backup,
  help,
  about;

  /// The tabs this device has. Keybinds are push-to-talk and the call keys,
  /// which a phone and the web have none of; clips are the desktop's
  /// ([HostPlatform.clipsCalls]); activity is what you play, which only a
  /// computer that can see its games has; search keeps messages on the
  /// device, which the web does not.
  static List<SettingsTab> get available => [
    for (final tab in values)
      if (switch (tab) {
        keybinds => HostPlatform.isDesktop,
        clips => HostPlatform.clipsCalls,
        activity => RunningGames.supported || Cs2Config.supported,
        search => !kIsWeb,
        _ => true,
      })
        tab,
  ];
}

/// What each tab is called, and its mark.
///
/// On the enum because three places name these — the desktop sidebar, the
/// phone's list, and the header above the contents — and they had drifted:
/// the last tab was "Cloud backup" on a desktop and "Backup & recovery key"
/// on a phone, while five screens elsewhere told people to find it under
/// "Settings → Account". It is where you sign in, so that is what it is
/// called, and there is now one place to say so.
extension SettingsTabLabel on SettingsTab {
  String get label => switch (this) {
    SettingsTab.appearance => 'Appearance',
    SettingsTab.general => 'General',
    SettingsTab.voiceAndAudio => 'Voice & audio',
    SettingsTab.clips => 'Clips',
    SettingsTab.activity => 'Activity',
    SettingsTab.search => 'Search',
    SettingsTab.keybinds => 'Keybinds',
    SettingsTab.backup => 'Account & backup',
    SettingsTab.help => 'Help',
    SettingsTab.about => 'About',
  };

  IconData get icon => switch (this) {
    SettingsTab.appearance => Icons.palette_outlined,
    SettingsTab.general => Icons.tune_rounded,
    SettingsTab.voiceAndAudio => Icons.headset_outlined,
    SettingsTab.clips => Icons.content_cut_rounded,
    SettingsTab.activity => Icons.sports_esports_outlined,
    SettingsTab.search => Icons.search_rounded,
    SettingsTab.keybinds => Icons.keyboard_outlined,
    SettingsTab.backup => Icons.cloud_outlined,
    SettingsTab.help => Icons.help_outline_rounded,
    SettingsTab.about => Icons.info_outline_rounded,
  };
}

/// A place in Settings to open at: a tab, and optionally one section in it
/// to scroll to and light up — for a notice whose "Fix it" leads there.
class SettingsTarget {
  final SettingsTab tab;
  final SettingsSection? section;

  const SettingsTarget(this.tab, {this.section});
}

/// Sections something outside Settings can point at.
enum SettingsSection {
  /// Voice & audio's "Other apps' volume during calls".
  ducking,
}
