import '../../data/classes/server.dart';

/// What the join form starts with, so nobody types the same two names on
/// every server.
///
/// The username is the central handle, when there is one: it is the name the
/// person chose for themselves once, and a server they are joining is a
/// place that name should follow them to. Without a central account there is
/// nothing to follow, and the field stays empty rather than guessing from
/// another server — a per-server username was chosen for that server.
///
/// The display name follows the most recent server instead. Central has no
/// display name, and the way somebody has been showing up everywhere else is
/// the best answer to how they want to show up here. Both are only defaults:
/// the fields stay editable.
///
/// Coming back to a server still on the list — kicked, or left — both are
/// the names already held there. The server keeps that membership and its
/// names whatever is typed, as the kick dialog promises ("back as
/// themselves"), so an empty username there was a field to fill in for
/// nothing.
class JoinDefaults {
  const JoinDefaults._();

  static ({String username, String displayName}) of({
    required String? centralHandle,
    required List<Server> servers,
    String? serverUrl,
    String? serverId,
  }) {
    final held = servers
        .where((s) => s.supabaseUrl == serverUrl && s.id == serverId)
        .firstOrNull
        ?.user;
    if (held != null && held.username.isNotEmpty) {
      return (username: held.username, displayName: held.displayName);
    }
    final latest = servers.isEmpty ? null : servers.last.user;
    return (
      username: centralHandle ?? '',
      displayName: latest?.displayName ?? '',
    );
  }
}
