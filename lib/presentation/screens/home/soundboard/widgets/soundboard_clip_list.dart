import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/soundboard_sound.dart';
import '../../../../common/lane_scroll_view.dart';
import 'sound_clip_button.dart';

/// The clips, one to a row, with the scrollbar in a lane of its own
/// ([LaneScrollView]) rather than over the clips' names.
class SoundboardClipList extends StatelessWidget {
  final List<SoundboardSound> sounds;

  /// The clips pressed a moment ago, tinted to say the press landed.
  final Set<String> pressed;

  /// Null while this person may not play clips here.
  final ValueChanged<SoundboardSound>? onPress;

  /// Round the rows, inside the scroll, so the scrollbar's lane is at the
  /// card's edge.
  final EdgeInsets padding;

  final bool compact;

  const SoundboardClipList({
    super.key,
    required this.sounds,
    required this.pressed,
    required this.onPress,
    this.padding = EdgeInsets.zero,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final onPress = this.onPress;
    return LaneScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: compact ? 6 : 2,
        children: [
          for (final sound in sounds)
            SoundClipButton(
              key: ValueKey(sound.id),
              sound: sound,
              compact: compact,
              justPressed: pressed.contains(sound.id),
              onTap: onPress == null ? null : () => onPress(sound),
            ),
        ],
      ),
    );
  }
}
