import 'package:material_ui/material_ui.dart';

import '../../../../../common/nav_row.dart';
import '../../../../../common/scroll_lane.dart';
import '../../../../../common/unread_badge.dart';
import '../../../../../theme/theme_context.dart';

/// A page-per-concern dialog's left-hand nav: one row per page the viewer may
/// see.
///
/// The settings screen's rows, so a page picker reads the same wherever it
/// is. Generic over the page enum because two dialogs share it — Manage
/// server and a channel's settings. Only the rows are here; which of them
/// exist is the caller's.
class ManageNav<T> extends StatelessWidget {
  final List<T> tabs;
  final T? active;
  final ValueChanged<T> onSelected;
  final String Function(T tab) labelOf;
  final IconData Function(T tab) iconOf;

  /// The whole width, as a phone's list of pages rather than a column beside
  /// one.
  final bool expand;

  /// Something waiting on a page — open reports — or null for none. A page
  /// answering 0 draws no badge.
  final int Function(T tab)? countOf;

  const ManageNav({
    super.key,
    required this.tabs,
    required this.active,
    required this.onSelected,
    required this.labelOf,
    required this.iconOf,
    this.expand = false,
    this.countOf,
  });

  static const double width = 196;

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    const padding = EdgeInsets.symmetric(horizontal: 10, vertical: 12);
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final tab in tabs)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: NavRow(
              icon: iconOf(tab),
              label: labelOf(tab),
              isUnread: (countOf?.call(tab) ?? 0) > 0,
              trailing: (countOf?.call(tab) ?? 0) > 0
                  ? UnreadBadge(count: countOf!(tab))
                  : null,
              // Nothing is selected in a phone's list — it is the way in,
              // and the page opened is on its own screen.
              isSelected: !expand && tab == active,
              pushes: expand,
              onTap: () => onSelected(tab),
            ),
          ),
      ],
    );
    // A phone's list sits in its page's scroll view already.
    if (expand) {
      return Container(
        color: themeState.bgSecondary,
        padding: padding,
        child: rows,
      );
    }
    // Beside a page, the column scrolls on its own: in a short window the
    // rows ran past the dialog's foot and Flutter drew its overflow stripes
    // over the last of them. The padding is inside the scroll, so the
    // scrollbar sits in the inset at the edge rather than over the rows.
    return Container(
      width: width,
      color: themeState.bgSecondary,
      child: ScrollLane(
        builder: (_, scroll, lane) => SingleChildScrollView(
          controller: scroll,
          padding: ScrollLane.pad(padding, lane),
          child: rows,
        ),
      ),
    );
  }
}
