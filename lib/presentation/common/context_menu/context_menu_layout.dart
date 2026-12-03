import 'package:material_ui/material_ui.dart';

/// Places a menu against the thing that opened it.
///
/// Menus are sized by their content — a member's menu is much taller than a
/// message's — so the position has to come from the child's *measured* size,
/// which is what [SingleChildLayoutDelegate] hands us. It used to be computed
/// against a guessed 320px: anchoring downward pinned the top edge to the
/// cursor and looked right, but flipping upward subtracted the guess instead of
/// the real height, leaving a band of empty space between a short menu and the
/// row it belonged to.
///
/// The anchor is a **rectangle**, because flipping has to know both of its
/// edges. A right-click anchors to a point ([ContextMenuLayout.atPoint]), where
/// the two coincide and flipping simply pivots about the cursor. A submenu
/// anchors to the row that opened it: it opens from the row's right edge, and
/// when it flips it opens from the row's *left* edge — the parent panel's outer
/// edge — so it lands beside the menu instead of on top of it.
class ContextMenuLayout extends SingleChildLayoutDelegate {
  /// What the menu hangs off, in overlay coordinates. The menu prefers to sit
  /// past [Rect.right] and below [Rect.top]; flipped, it sits before
  /// [Rect.left] and above [Rect.bottom].
  final Rect anchor;

  /// Kept clear of the screen edges, so a menu pushed against one still reads
  /// as floating above the app rather than welded to the side of it.
  final double margin;

  /// Hangs the menu with its middle level with the anchor, rather than its
  /// top: a person's menu is most of a window tall, and opened from a row
  /// it ran down from the row or, flipped, up from it. Centred, the row is
  /// in the middle of what it opened.
  final bool centred;

  const ContextMenuLayout({
    required this.anchor,
    this.margin = 8,
    this.centred = false,
  });

  /// Anchors to a single point — a cursor. Flipping pivots about it, so the
  /// menu hugs the cursor whichever way it opens.
  ContextMenuLayout.atPoint(
    Offset target, {
    this.margin = 8,
    this.centred = false,
  }) : anchor = Rect.fromLTWH(target.dx, target.dy, 0, 0);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest).deflate(EdgeInsets.all(margin));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // Open down and to the right by default. Flip only when the menu genuinely
    // doesn't fit *and* the other side has more room — near the middle of the
    // screen, down beats a cramped up.
    final roomBelow = size.height - anchor.top - margin;
    final roomAbove = anchor.bottom - margin;
    final flipUp = childSize.height > roomBelow && roomAbove > roomBelow;

    final roomRight = size.width - anchor.right - margin;
    final roomLeft = anchor.left - margin;
    final flipLeft = childSize.width > roomRight && roomLeft > roomRight;

    return Offset(
      _clamp(
        flipLeft ? anchor.left - childSize.width : anchor.right,
        size.width - childSize.width - margin,
      ),
      _clamp(
        centred
            ? anchor.center.dy - childSize.height / 2
            : flipUp
            ? anchor.bottom - childSize.height
            : anchor.top,
        size.height - childSize.height - margin,
      ),
    );
  }

  /// Keeps [value] within `[margin, limit]`, preferring the near edge when the
  /// menu is larger than the space — a menu that can't fit should run off the
  /// far side, not be pushed off the near one.
  double _clamp(double value, double limit) {
    if (limit < margin) return margin;
    return value.clamp(margin, limit);
  }

  @override
  bool shouldRelayout(ContextMenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      margin != oldDelegate.margin ||
      centred != oldDelegate.centred;
}
