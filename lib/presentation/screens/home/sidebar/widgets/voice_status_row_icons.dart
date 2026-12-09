import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/participant_info.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../logic/services/voice_status_icons.dart';
import '../../../../common/controller_glyph.dart';
import '../../../../theme/app_motion.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/theme_context.dart';
import '../../channels/channel_list/widgets/voice_channel_tile/widgets/roster_row_metrics.dart';

/// The status icons at the end of a roster row: what somebody is sharing, and
/// whether they can hear or be heard.
///
/// Red is something being *denied* — a microphone off, ears closed. A
/// push-to-talk microphone waiting for its key is grey: nobody has refused
/// anything, they are just not talking. Sharing is
/// the accent instead: it is not a problem, it is the thing you might want to
/// go and look at. A bot that cannot hear is grey: that is how a bot comes,
/// not something anybody did to it, and a red mark on every music bot would
/// drown out the ones that mean something. Clipping is grey too: worth
/// knowing, but nothing is wrong, and so is a game being played (the member
/// list's controller, [ControllerGlyph]), which turns red while they are dead
/// in CS2.
class VoiceStatusRowIcons extends StatelessWidget {
  final ParticipantInfo participant;

  /// Whether this listener has muted them for themselves.
  final bool mutedForYou;

  /// A bot with no listening grant for this channel.
  final bool cannotHear;

  /// Whether this listener hides their voice from them.
  final bool hiddenFromThem;

  /// The game their presence says they are playing (#25), for the
  /// controller's tooltip.
  final String? playing;

  const VoiceStatusRowIcons({
    super.key,
    required this.participant,
    required this.mutedForYou,
    this.cannotHear = false,
    this.hiddenFromThem = false,
    this.playing,
  });

  /// Shared with the row for a call you are not in, which has no live state
  /// but knows the grant all the same.
  static const cannotHearTooltip =
      'Can’t hear the call. This bot hasn’t been allowed to listen here';

  /// Shared with the row for a call you are not in: the choice holds in
  /// every call, so it shows before you meet them in one.
  static const hiddenFromThemTooltip = 'Your voice is hidden from them';

  /// Shared with the call's tiles, which mark it by the name.
  static const clippingTooltip = 'Clipping on';

  /// Dead in CS2, and what that does to them for you at [volume]
  /// (`ParticipantInfo.cs2DeadVolume`): a voice gone quiet says why. Shared
  /// with the call's tiles and the card.
  static String deadTooltip(double volume) => volume <= 0
      ? 'Dead in CS2 · muted for you'
      : volume < 1
      ? 'Dead in CS2 · lowered for you'
      : 'Dead in CS2';

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final size = RosterRowMetrics.of(context).iconSize;
    final icons = voiceStatusIcons(
      participant,
      mutedForYou: mutedForYou,
      cannotHear: cannotHear,
      hiddenFromThem: hiddenFromThem,
      playing: playing != null,
    ).toList();

    // Somebody muting is something that happened to the row, not a redraw:
    // the marks pop in and shrink away rather than blinking. Keyed on the
    // whole set, so only a change animates.
    return AnimatedSwitcher(
      duration: AppMotion.state,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: CurvedAnimation(parent: animation, curve: AppMotion.pop),
          child: child,
        ),
      ),
      child: Row(
        key: ValueKey(icons.join(',')),
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          for (final icon in icons)
            Tooltip(
              message: switch (icon) {
                VoiceStatusIcon.playing when playing != null =>
                  'Playing $playing',
                VoiceStatusIcon.cs2Dead => deadTooltip(
                  participant.cs2DeadVolume,
                ),
                _ => tooltipOf(icon),
              },
              child: markOf(icon, size: size, color: colorOf(icon, theme)),
            ),
        ],
      ),
    );
  }

  /// The mark for [icon], shared with the member card's words so a state
  /// looks the same in both places.
  static Color colorOf(VoiceStatusIcon icon, ThemeState theme) =>
      switch (icon) {
        VoiceStatusIcon.sharingScreen ||
        VoiceStatusIcon.sharingSound => theme.accentBright,
        VoiceStatusIcon.cannotHear ||
        VoiceStatusIcon.waitingToTalk ||
        VoiceStatusIcon.clipping ||
        VoiceStatusIcon.playing => theme.textTertiary,
        VoiceStatusIcon.mutedForYou || VoiceStatusIcon.hiddenFromThem =>
          CustomColors.error.withValues(alpha: 0.7),
        VoiceStatusIcon.deafenedByModerator ||
        VoiceStatusIcon.mutedByModerator => CustomColors.error.withValues(
          alpha: 0.85,
        ),
        _ => CustomColors.error,
      };

  static IconData iconOf(VoiceStatusIcon icon) => switch (icon) {
    // The same screen the call controls show while you are sharing one, so
    // the icon means one thing wherever it turns up.
    VoiceStatusIcon.sharingScreen => Icons.monitor_outlined,
    VoiceStatusIcon.sharingSound => Icons.graphic_eq_rounded,
    // Scissors: what is kept is a clip of the call, not a recording of it.
    VoiceStatusIcon.clipping => Icons.content_cut_rounded,
    // Drawn as a [ControllerGlyph] by [markOf]; this is its stand-in.
    VoiceStatusIcon.playing ||
    VoiceStatusIcon.cs2Dead => Icons.sports_esports_outlined,
    VoiceStatusIcon.deafened ||
    VoiceStatusIcon.deafenedByModerator ||
    VoiceStatusIcon.cannotHear => Icons.headset_off,
    VoiceStatusIcon.muted ||
    VoiceStatusIcon.mutedByModerator ||
    VoiceStatusIcon.waitingToTalk => Icons.mic_off,
    // Not a crossed microphone: they have not muted themselves, you have
    // turned them off — the same distinction the volume slider makes.
    VoiceStatusIcon.mutedForYou => Icons.volume_off,
    // The one the menu item and the card's button use.
    VoiceStatusIcon.hiddenFromThem => Icons.voice_over_off_rounded,
  };

  /// The mark for [icon] at [size]: the member list's controller for a game
  /// being played, and for dead in CS2; an [Icon] for the rest.
  static Widget markOf(
    VoiceStatusIcon icon, {
    required double size,
    required Color color,
  }) => switch (icon) {
    VoiceStatusIcon.playing ||
    VoiceStatusIcon.cs2Dead => ControllerGlyph(size: size, color: color),
    _ => Icon(iconOf(icon), size: size, color: color),
  };

  /// The words for [icon], shared with the call's tiles.
  static String tooltipOf(VoiceStatusIcon icon) => switch (icon) {
    VoiceStatusIcon.sharingScreen => 'Sharing their screen',
    VoiceStatusIcon.sharingSound => 'Sharing sound',
    VoiceStatusIcon.clipping => clippingTooltip,
    VoiceStatusIcon.playing => 'Playing a game',
    VoiceStatusIcon.cs2Dead => deadTooltip(1),
    VoiceStatusIcon.deafened => 'Deafened — they can’t hear the call',
    VoiceStatusIcon.deafenedByModerator => 'Deafened by a moderator',
    VoiceStatusIcon.cannotHear => cannotHearTooltip,
    VoiceStatusIcon.muted => 'Muted',
    VoiceStatusIcon.mutedByModerator => 'Muted by a moderator',
    VoiceStatusIcon.waitingToTalk => 'Push to talk',
    VoiceStatusIcon.mutedForYou => 'Muted for you',
    VoiceStatusIcon.hiddenFromThem => hiddenFromThemTooltip,
  };
}
