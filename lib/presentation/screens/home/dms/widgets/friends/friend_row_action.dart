import 'package:material_ui/material_ui.dart';

/// One thing you can do to a person from a row in the friends list.
///
/// A value rather than a widget so that the row stays a row: which actions
/// exist depends entirely on where you stand with someone — accept and decline
/// for a request, unfriend and block for a friend, unblock for a block — and
/// the row should not be a switch over [FriendshipState] with five branches of
/// buttons inside it.
class FriendRowAction {
  final IconData icon;

  /// What the action is called: the hover text of an icon button, and the
  /// item's name in a menu or on a profile.
  final String tooltip;

  /// Words to draw on the friends page's row instead of an icon. The few
  /// actions a row is for (Accept, Decline, Cancel request, Unblock) say what
  /// they do; a row of round icons asked people to hover each one to find out.
  final String? label;

  /// The one action a row is for, drawn in the accent: Accept.
  final bool isPrimary;

  /// Kept behind the row's ⋯ rather than on it: what ends a friendship is
  /// not something to leave a click away beside Message.
  final bool inMore;

  final VoidCallback onTap;

  /// Draws in the error colour. For the ones that end something: decline,
  /// unfriend, block.
  final bool isDangerous;

  const FriendRowAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isDangerous = false,
    this.label,
    this.isPrimary = false,
    this.inMore = false,
  });
}
