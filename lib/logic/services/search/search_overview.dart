import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/server.dart';
import 'search_index.dart';
import 'search_support.dart';

/// Where a server stands for search, as settings shows it.
enum SearchServerState {
  /// It answered that it cannot tell this device what was deleted, so
  /// nothing of it is kept (`docs/message-search/DESIGN.md`, *Older servers*).
  needsUpdate,

  /// Never asked yet: out of reach so far.
  notChecked,

  searchable,
}

/// One row of settings' list: a server, or Rift DMs when [server] is null.
class SearchServerRow {
  final Server? server;
  final SearchServerState state;

  /// What the index holds from it: a server's channels and its DMs.
  final int messages;

  const SearchServerRow({
    required this.server,
    required this.state,
    required this.messages,
  });
}

/// The search tab's picture of the index: how much it holds, and each
/// server's state.
abstract final class SearchOverview {
  /// Read when the tab opens and after each change.
  static Future<({SearchStats stats, List<SearchServerRow> rows})> read(
    List<Server> servers, {
    SearchIndex? index,
    SearchSupport? support,
  }) async {
    final idx = index ?? SearchIndex.instance;
    final sup = support ?? SearchSupport.instance;
    final answers = <String, bool?>{
      for (final s in servers) _scopeOf(s): await sup.answer(_scopeOf(s)),
    };
    return (
      stats: await idx.stats(),
      rows: rows(
        servers: servers,
        counts: await idx.countsByScope(),
        answers: answers,
        central: await sup.answer(MessageCacheSlot.centralScope),
      ),
    );
  }

  /// Those needing an update first, as the ones to act on, then those not
  /// asked yet, then the rest; each group in the server list's order. A
  /// server you are banned from is left out. Rift
  /// DMs come last among theirs, and only once central has answered: its
  /// answer goes with the account, so a sign-out takes the row too.
  static List<SearchServerRow> rows({
    required List<Server> servers,
    required Map<String, int> counts,
    required Map<String, bool?> answers,
    required bool? central,
  }) {
    final all = [
      // Banned: the catch-up drops its scopes and asks nothing, so there
      // is no state to show, and nothing of it is searched.
      for (final s in servers)
        if (s.user?.isBanned != true)
          SearchServerRow(
            server: s,
            state: _stateOf(answers[_scopeOf(s)]),
            messages: MessageCacheSlot.scopesOfServer(
              s.supabaseUrl,
              s.id,
            ).fold(0, (sum, scope) => sum + (counts[scope] ?? 0)),
          ),
      if (central != null)
        SearchServerRow(
          server: null,
          state: _stateOf(central),
          messages: counts[MessageCacheSlot.centralScope] ?? 0,
        ),
    ];
    return [
      for (final state in SearchServerState.values)
        ...all.where((r) => r.state == state),
    ];
  }

  static int needingUpdate(List<SearchServerRow> rows) =>
      rows.where((r) => r.state == SearchServerState.needsUpdate).length;

  /// The server scope carries the answer for the server's DMs too.
  static String _scopeOf(Server s) =>
      MessageCacheSlot.serverScope(s.supabaseUrl, s.id);

  static SearchServerState _stateOf(bool? answer) => switch (answer) {
    true => SearchServerState.searchable,
    false => SearchServerState.needsUpdate,
    null => SearchServerState.notChecked,
  };
}
