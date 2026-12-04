import 'package:material_ui/material_ui.dart';

import 'scroll_lane.dart';

/// A [SingleChildScrollView] with its scrollbar in a lane of its own
/// ([ScrollLane]), for content that is not a list of rows built on demand.
class LaneScrollView extends StatelessWidget {
  final Widget child;

  /// Round the content, as [SingleChildScrollView.padding]; its right side
  /// widens to the lane while the view scrolls ([ScrollLane.pad]). Inside the
  /// scroll rather than round it, so the thumb runs at the very edge of the
  /// panel it is in.
  final EdgeInsets padding;

  /// How far the thumb stays from the view's top and bottom: clear of a
  /// card's rounded corner when the view reaches one.
  final double endMargin;

  final ScrollController? controller;

  const LaneScrollView({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.endMargin = 0,
    this.controller,
  });

  @override
  Widget build(BuildContext context) {
    return ScrollLane(
      controller: controller,
      endMargin: endMargin,
      builder: (context, controller, lane) => SingleChildScrollView(
        controller: controller,
        padding: ScrollLane.pad(padding, lane),
        child: child,
      ),
    );
  }
}
