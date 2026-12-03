import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/stored_clip.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/services/clock_time.dart';
import '../../../../common/row_delete_button.dart';
import '../../../../theme/app_motion.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// One kept clip: when, where and how long. A press opens it in the trim
/// view; the bin deletes it.
///
/// Laid out as a soundboard row is: a glyph in a box of its own (a call in a
/// channel, or one with a person), the time over the place, the length at the
/// end. The bin takes the length's place under the pointer, so a list of them
/// is not a column of bins.
class ClipHistoryRow extends StatefulWidget {
  final StoredClip clip;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  const ClipHistoryRow({
    super.key,
    required this.clip,
    required this.onOpen,
    required this.onDelete,
  });

  /// `m:ss`: a clip is a whole length, the nearest second.
  static String lengthLabel(Duration d) {
    final seconds = (d.inMilliseconds / 1000).round();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  State<ClipHistoryRow> createState() => _ClipHistoryRowState();
}

class _ClipHistoryRowState extends State<ClipHistoryRow> {
  /// The glyph's box, and its corner, as a soundboard row's.
  static const double _glyphBox = 26;
  static const double _glyphRadius = 6;

  bool _hovered = false;

  /// The bin is shown to the keyboard too, once Tab reaches it.
  bool _binFocused = false;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final clip = widget.clip;
    final radius = BorderRadius.circular(K.radiusRow);
    final bin = _hovered || _binFocused;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          InkWell(
            mouseCursor: WidgetStateMouseCursor.clickable,
            borderRadius: radius,
            hoverColor: theme.bgHover,
            onTap: widget.onOpen,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              // Room at the end for the length, or the bin in its place.
              padding: const EdgeInsets.fromLTRB(6, 4, 44, 4),
              child: Row(
                spacing: 10,
                children: [
                  Container(
                    width: _glyphBox,
                    height: _glyphBox,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.bgHover,
                      borderRadius: BorderRadius.circular(_glyphRadius),
                    ),
                    child: Icon(
                      clip.fromDmCall
                          ? Icons.call_outlined
                          : Icons.volume_up_outlined,
                      size: K.iconInline,
                      color: theme.textTertiary,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatClock(clip.at.toLocal()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.row.copyWith(color: theme.textPrimary),
                        ),
                        Text(
                          clip.place,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.meta.copyWith(
                            color: theme.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 10,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: bin ? 0 : 1,
                duration: AppMotion.react,
                child: Text(
                  ClipHistoryRow.lengthLabel(clip.duration),
                  style: AppText.figure.copyWith(color: theme.textQuaternary),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            child: IgnorePointer(
              ignoring: !bin,
              child: AnimatedOpacity(
                opacity: bin ? 1 : 0,
                duration: AppMotion.react,
                child: Focus(
                  skipTraversal: true,
                  onFocusChange: (focused) =>
                      setState(() => _binFocused = focused),
                  child: RowDeleteButton(
                    tooltip: 'Delete clip',
                    onPressed: widget.onDelete,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
