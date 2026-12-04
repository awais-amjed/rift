import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';

/// Builds a vertical scroll view whose scrollbar has a lane of its own.
///
/// The platform's scrollbar is drawn over the edge of what scrolls, so when a
/// list sat inside its panel's padding the thumb ran in from the panel's edge
/// and over the right end of every row: a member's menu's figures, the
/// soundboard's clip names. This turns that one off and draws its own, and
/// hands [builder] the width of a lane to leave clear on the right. A list
/// puts its padding inside the scroll ([ListView.padding]), its right inset
/// at least the lane ([pad]), so the thumb runs at the panel's very edge and
/// the rows stop short of it. The lane is 0 while everything fits, so a list
/// that does not scroll keeps its own inset.
///
/// Whatever scrolls must use the controller it is handed: the thumb follows
/// that one, and a nested scroll view (a row of chips that scrolls sideways)
/// is not mistaken for it.
class ScrollLane extends StatefulWidget {
  final Widget Function(
    BuildContext context,
    ScrollController controller,
    double lane,
  )
  builder;

  /// The list's own, when something else moves it too (jump to a message,
  /// keep the selection in view). Without one the lane makes its own.
  final ScrollController? controller;

  /// How far the thumb stays from the view's top and bottom: clear of a
  /// card's rounded corner when the view reaches one.
  final double endMargin;

  const ScrollLane({
    super.key,
    required this.builder,
    this.controller,
    this.endMargin = 0,
  });

  /// The lane: the thumb and a little air either side of it.
  static const double gutter = K.scrollLane;
  static const double thumb = K.scrollThumb;

  /// Between the thumb and the edge it runs along.
  static const double edge = (gutter - thumb) / 2;

  /// [padding] with its right side at least [lane]: a list's own inset
  /// already clear of the thumb stays as it is.
  static EdgeInsets pad(EdgeInsets padding, double lane) =>
      padding.right >= lane ? padding : padding.copyWith(right: lane);

  @override
  State<ScrollLane> createState() => _ScrollLaneState();
}

class _ScrollLaneState extends State<ScrollLane> {
  ScrollController? _own;

  ScrollController get _controller =>
      widget.controller ?? (_own ??= ScrollController());

  /// Whether the content is taller than the view, which is when the lane is
  /// taken. Learned from the scroll position after each layout.
  bool _scrolls = false;

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetricsNotification note) {
    // Only this view's own position: a sideways row inside it reports too.
    if (note.depth != 0) return false;
    final scrolls = note.metrics.maxScrollExtent > 0;
    if (scrolls != _scrolls) setState(() => _scrolls = scrolls);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // The theme's thumb colour (`app_theme.dart`), so a lane's thumb and
    // every other scrollbar are one colour.
    final thumbColor = ScrollbarTheme.of(context).thumbColor?.resolve({});
    final controller = _controller;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _onMetrics,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: RawScrollbar(
          controller: controller,
          thickness: ScrollLane.thumb,
          radius: const Radius.circular(K.radiusPill),
          thumbColor: thumbColor,
          // Only while scrolling, fading out after (owner, Dec 3). The lane
          // stays taken while the list overflows, so nothing moves when the
          // thumb comes and goes.
          thumbVisibility: false,
          crossAxisMargin: ScrollLane.edge,
          mainAxisMargin: widget.endMargin,
          notificationPredicate: (note) => note.depth == 0,
          child: widget.builder(
            context,
            controller,
            _scrolls ? ScrollLane.gutter : 0,
          ),
        ),
      ),
    );
  }
}
