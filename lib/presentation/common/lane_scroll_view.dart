import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/theme_context.dart';

/// A scroll view whose scrollbar has a lane of its own.
///
/// The platform's scrollbar is drawn over the edge of what scrolls, which in a
/// popover is the right end of every row: the thumb sat on a member's menu's
/// figures and on the soundboard's clip names. This turns that one off and
/// draws its own in a gutter the content stops short of. The gutter is only
/// taken while there is something to scroll, so a menu that fits keeps its
/// whole width.
class LaneScrollView extends StatefulWidget {
  final Widget child;

  /// Round the content, as [SingleChildScrollView.padding]; the lane is
  /// added to its right while the view scrolls. Inside the scroll rather
  /// than round it, so the thumb runs at the very edge of the card it is in.
  final EdgeInsets padding;

  /// How far the thumb stays from the view's top and bottom: clear of a
  /// card's rounded corner when the view reaches one.
  final double endMargin;

  const LaneScrollView({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.endMargin = 0,
  });

  /// The lane: the thumb and a little air either side of it.
  static const double gutter = 12;
  static const double thumb = 6;

  @override
  State<LaneScrollView> createState() => _LaneScrollViewState();
}

class _LaneScrollViewState extends State<LaneScrollView> {
  final _scroll = ScrollController();

  /// Whether the content is taller than the view, which is when the lane is
  /// taken. Learned from the scroll position after each layout.
  bool _scrolls = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetricsNotification note) {
    final scrolls = note.metrics.maxScrollExtent > 0;
    if (scrolls != _scrolls) setState(() => _scrolls = scrolls);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: RawScrollbar(
          controller: _scroll,
          thickness: LaneScrollView.thumb,
          radius: const Radius.circular(K.radiusPill),
          thumbColor: theme.borderElevated,
          // Shown whenever there is more below: it is how a reader learns
          // the list goes on past the edge.
          thumbVisibility: _scrolls,
          crossAxisMargin: (LaneScrollView.gutter - LaneScrollView.thumb) / 2,
          mainAxisMargin: widget.endMargin,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: widget.padding.add(
              EdgeInsets.only(right: _scrolls ? LaneScrollView.gutter : 0),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
