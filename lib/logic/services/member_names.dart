import 'package:flutter/foundation.dart' show mapEquals;

import '../cubits/server_members/server_members_cubit.dart';

/// What the voice list calls people: their names on the member list.
///
/// Never the name a presence entry gives. Realtime takes any member's word
/// for whose entry it is, so a name from there could be anybody's words
/// under anybody's id; the member list reads each row from the server, where
/// only its owner can change it (signed presence).
abstract final class MemberNames {
  /// Every name [state] holds, by user id: [previous] itself when nothing
  /// changed, so a reader comparing by identity redraws only for a change.
  static Map<String, String> of(
    ServerMembersState state, {
    Map<String, String>? previous,
  }) {
    final names = {
      for (final member in state.byId.values) member.id: member.displayName,
    };
    return previous != null && mapEquals(previous, names) ? previous : names;
  }
}
