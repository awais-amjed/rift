import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/soundboard_sound.dart';
import '../../../../../data/constants.dart';
import '../../../../theme/theme_context.dart';
import 'sound_clip_button.dart';

/// The clips, one to a row, with the scrollbar in a lane of its own.
///
/// The platform's scrollbar is drawn over the edge of what scrolls, which
/// here was the right end of every row: the thumb sat on the clips' names.
/// This list turns it off and draws its own in a gutter the rows stop short
/// of, so the two never meet.
class SoundboardClipList extends StatefulWidget {
  final List<SoundboardSound> sounds;

  /// The clips pressed a moment ago, tinted to say the press landed.
  final Set<String> pressed;

  /// Null while this person may not play clips here.
  final ValueChanged<SoundboardSound>? onPress;

  final bool compact;

  const SoundboardClipList({
    super.key,
    required this.sounds,
    required this.pressed,
    required this.onPress,
    this.compact = false,
  });

  /// The scrollbar's lane: the thumb's width and a little air either side.
  static const double _gutter = 12;
  static const double _thumb = 6;

  @override
  State<SoundboardClipList> createState() => _SoundboardClipListState();
}

class _SoundboardClipListState extends State<SoundboardClipList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final onPress = widget.onPress;
    final gap = widget.compact ? 6.0 : 2.0;

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: RawScrollbar(
        controller: _scroll,
        thickness: SoundboardClipList._thumb,
        radius: const Radius.circular(K.radiusPill),
        thumbColor: theme.borderElevated,
        // Shown whenever the list scrolls at all: it is how a reader learns
        // there are more clips below the card's edge.
        thumbVisibility: true,
        crossAxisMargin:
            (SoundboardClipList._gutter - SoundboardClipList._thumb) / 2,
        child: ListView.separated(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.only(right: SoundboardClipList._gutter),
          itemCount: widget.sounds.length,
          separatorBuilder: (_, _) => SizedBox(height: gap),
          itemBuilder: (context, i) {
            final sound = widget.sounds[i];
            return SoundClipButton(
              key: ValueKey(sound.id),
              sound: sound,
              compact: widget.compact,
              justPressed: widget.pressed.contains(sound.id),
              onTap: onPress == null ? null : () => onPress(sound),
            );
          },
        ),
      ),
    );
  }
}
