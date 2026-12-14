import 'package:material_ui/material_ui.dart';

import '../theme/theme_context.dart';
import 'loading_dots.dart';

/// The dots at the end of a paged list while the next page loads — which is
/// also what tells somebody the list has not simply stopped.
class ListLoadingFooter extends StatefulWidget {
  /// Asked for the next page whenever the footer is laid out, which is when
  /// it is on screen or about to be. A list that fits its window has nothing
  /// to scroll, so a load hung only on scrolling never came and the dots
  /// spun for good. Called after the frame, and again each time the list
  /// around it rebuilds with the footer still there, so the caller's load
  /// must be safe to ask twice (a no-op while one is in flight).
  final VoidCallback? onShown;

  const ListLoadingFooter({super.key, this.onShown});

  @override
  State<ListLoadingFooter> createState() => _ListLoadingFooterState();
}

class _ListLoadingFooterState extends State<ListLoadingFooter> {
  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(ListLoadingFooter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ask();
  }

  void _ask() {
    final onShown = widget.onShown;
    if (onShown == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) onShown();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: LoadingDots(color: context.theme.accentBright, dotSize: 5),
      ),
    );
  }
}
