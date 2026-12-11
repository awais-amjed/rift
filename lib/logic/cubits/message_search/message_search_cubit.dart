import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/search_hit.dart';
import '../../services/mention_name_cache.dart';
import '../../services/search/search_index.dart';
import '../../services/search/search_mention_names.dart';

part 'message_search_state.dart';

/// How the cubit asks the index: [SearchIndex.search]'s shape, so a test can
/// answer in its own order.
typedef MessageSearchFn =
    Future<List<SearchHit>> Function(
      String input,
      SearchScope scope, {
      int limit,
      int? beforeRowId,
    });

/// The search panel's words, where they look, and what came back.
///
/// Held by the conversation's view rather than by the panel, so closing the
/// panel to read a result and opening it again finds the same words and
/// results. Opened in another conversation, it starts over.
///
/// Every search is numbered, and an answer to any but the latest is thrown
/// away: the index answers in its own time, and a slow answer to "stre" must
/// not land over a quick one to "stream".
class MessageSearchCubit extends Cubit<MessageSearchState> {
  /// Long enough that a word typed at speed is searched once, short enough
  /// that the answer seems to come as the typing stops.
  static const Duration debounce = Duration(milliseconds: 150);

  final MessageSearchFn _search;
  final int pageSize;

  /// Who a channel result's `@names` are. Null looks nobody up.
  final MentionLookup? _names;

  /// Per channel, the names asked about and those that answered.
  final Map<MessageCacheSlot, MentionNameCache> _mentions = {};
  Timer? _timer;
  int _asked = 0;

  MessageSearchCubit({
    MessageSearchFn? search,
    this.pageSize = 50,
    MentionLookup? names,
  }) : _search = search ?? SearchIndex.instance.search,
       _names = names,
       super(const MessageSearchState());

  /// The panel opened in the conversation [home]. The same one keeps what
  /// was searched; another starts over.
  void openIn(SearchScope home) {
    if (state.home == home) return;
    _timer?.cancel();
    _asked++;
    _mentions.clear();
    emit(MessageSearchState(scope: home, home: home));
  }

  void setQuery(String query) {
    _timer?.cancel();
    // Whatever is still out answers words that are no longer in the field.
    _asked++;
    if (query.trim().isEmpty) {
      emit(
        state.copyWith(
          query: query,
          hits: const [],
          loading: false,
          hasMore: false,
        ),
      );
      return;
    }
    emit(state.copyWith(query: query, loading: true));
    _timer = Timer(debounce, _run);
  }

  void setScope(SearchScope scope) {
    if (scope == state.scope) return;
    _timer?.cancel();
    _asked++;
    emit(state.copyWith(scope: scope, hits: const [], hasMore: false));
    if (state.searching) {
      emit(state.copyWith(loading: true));
      unawaited(_run());
    }
  }

  /// The next page, below the last hit shown.
  void loadMore() {
    if (!state.hasMore || state.loading || state.hits.isEmpty) return;
    emit(state.copyWith(loading: true));
    unawaited(_page(below: state.hits.last.rowId));
  }

  /// A result that turned out to be gone when opened.
  void drop(SearchHit hit) =>
      emit(state.copyWith(hits: [...state.hits.where((h) => h != hit)]));

  Future<void> _run() => _page(below: null);

  Future<void> _page({required int? below}) async {
    // A first page starts a new search; a further one belongs to the current.
    final ask = below == null ? ++_asked : _asked;
    final query = state.query;
    final scope = state.scope;
    final hits = await _search(
      query,
      scope,
      limit: pageSize,
      beforeRowId: below,
    );
    if (isClosed || ask != _asked) return;
    emit(
      state.copyWith(
        hits: below == null ? hits : [...state.hits, ...hits],
        loading: false,
        hasMore: hits.length == pageSize,
      ),
    );
    unawaited(_lookUpNames(hits));
  }

  // ── Names ──────────────────────────────────────────

  /// The `@names` in channel results not asked about yet, one read per
  /// channel. A DM's are drawn as typed, as in its chat.
  Future<void> _lookUpNames(List<SearchHit> hits) async {
    final lookup = _names;
    if (lookup == null) return;
    final wanted = <MessageCacheSlot, List<String>>{};
    for (final hit in hits) {
      if (hit.slot.channelId == null) continue;
      final cache = _mentions.putIfAbsent(hit.slot, MentionNameCache.new);
      final names = cache.unasked(SearchMentionNames.namesIn(hit.snippet));
      if (names.isNotEmpty) (wanted[hit.slot] ??= []).addAll(names);
    }
    await Future.wait([
      for (final entry in wanted.entries)
        _lookUp(lookup, entry.key, entry.value),
    ]);
  }

  Future<void> _lookUp(
    MentionLookup lookup,
    MessageCacheSlot slot,
    List<String> names,
  ) async {
    Map<String, String> found;
    try {
      found = await lookup(slot, names);
    } catch (_) {
      found = const {};
    }
    final cache = _mentions[slot];
    if (isClosed || cache == null) return;
    if (found.isEmpty) {
      // Nobody, or a read that failed: the two look alike, so ask again
      // rather than leave the names as typed for good (as the chat does).
      cache.forget(names);
      return;
    }
    cache.remember(found);
    emit(
      state.copyWith(mentionNames: {...state.mentionNames, slot: cache.names}),
    );
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
