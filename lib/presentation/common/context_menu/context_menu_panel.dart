import 'package:material_ui/material_ui.dart';

import '../../../logic/cubits/theme/theme_cubit.dart';
import '../../theme/app_text.dart';
import '../../theme/theme_context.dart';
import '../back_chevron_button.dart';
import '../lane_scroll_view.dart';
import '../popover_surface.dart';
import 'context_menu_sheet.dart';

/// The floating card a context menu's rows sit in.
///
/// Elevated surface plus a real shadow, because a menu that only differed
/// from the panel behind it by a hairline border would read as part of the
/// layout rather than something opened on top of it.
class ContextMenuPanel extends StatelessWidget {
  /// Small uppercase label above the items — MEMBER, SERVER.
  final String? heading;

  /// Second line under [heading], usually the subject's name.
  final String? subheading;

  /// Sits beside [subheading] — the subject's avatar or server icon, so the
  /// menu says *which* one it belongs to at a glance.
  final Widget? leading;

  /// A third, quieter line — a server's host, a member's handle.
  final String? caption;

  final List<Widget> children;
  final double maxWidth;

  /// The most the card may take, its rows scrolling under it — a dropdown's
  /// long list. Otherwise only the window bounds it.
  final double? maxHeight;

  const ContextMenuPanel({
    super.key,
    required this.children,
    this.heading,
    this.subheading,
    this.leading,
    this.caption,
    this.maxWidth = 232,
    this.maxHeight,
  });

  /// Between the card's edge and its rows.
  static const double _inset = 6;

  @override
  Widget build(BuildContext context) {
    final sheet = ContextMenuPresentation.of(context);
    final themeState = context.theme;
    // In a sheet the sheet is the surface: full width, no card of its own,
    // and a rule under the heading because there is no card edge to end
    // the heading against.
    if (sheet != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading != null) ...[
              Row(
                children: [
                  if (sheet.popSubmenu != null)
                    BackChevronButton(onPressed: sheet.popSubmenu),
                  Expanded(child: _buildHeading(themeState)),
                ],
              ),
              Divider(height: 9, color: themeState.borderPrimary),
            ],
            ...children,
          ],
        ),
      );
    }
    // The rows scroll under the heading when the window is shorter than the
    // menu: the layout caps the panel at the window's height, and a member's
    // menu, which ran to Kick and Ban at the bottom, was cut off in a window
    // 650 px tall.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        maxHeight: maxHeight ?? double.infinity,
      ),
      child: PopoverSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(_inset, _inset, _inset, 0),
                child: _buildHeading(themeState),
              ),
            Flexible(
              // The scrollbar in a lane of its own, not over the rows, and
              // at the card's edge: the inset is inside the scroll.
              child: LaneScrollView(
                padding: EdgeInsets.fromLTRB(
                  _inset,
                  heading == null ? _inset : 0,
                  _inset,
                  _inset,
                ),
                endMargin: PopoverSurface.thumbEnds,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeading(ThemeState themeState) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            heading!.toUpperCase(),
            style: AppText.sectionLabel.copyWith(
              color: themeState.textTertiary,
            ),
          ),
          if (subheading != null) ...[
            const SizedBox(height: 5),
            Row(
              spacing: 8,
              children: [
                ?leading,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        subheading!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.row.copyWith(
                          color: themeState.textPrimary,
                        ),
                      ),
                      if (caption != null)
                        Text(
                          caption!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.meta.copyWith(
                            color: themeState.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
