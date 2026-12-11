part of 'message_search_cubit.dart';

class MessageSearchState extends Equatable {
  /// What is in the field, as typed.
  final String query;

  /// Where it looks now.
  final SearchScope scope;

  /// The conversation the search was opened in: the first chip, and where it
  /// goes back to when opened in another one.
  final SearchScope? home;

  /// Newest first.
  final List<SearchHit> hits;

  /// A search or a further page is out, or typing has not settled yet.
  final bool loading;

  /// The last page came back full, so there may be more below it.
  final bool hasMore;

  const MessageSearchState({
    this.query = '',
    this.scope = const SearchScope.everything(),
    this.home,
    this.hits = const [],
    this.loading = false,
    this.hasMore = false,
  });

  /// The field holds something to search for.
  bool get searching => query.trim().isNotEmpty;

  MessageSearchState copyWith({
    String? query,
    SearchScope? scope,
    SearchScope? home,
    List<SearchHit>? hits,
    bool? loading,
    bool? hasMore,
  }) => MessageSearchState(
    query: query ?? this.query,
    scope: scope ?? this.scope,
    home: home ?? this.home,
    hits: hits ?? this.hits,
    loading: loading ?? this.loading,
    hasMore: hasMore ?? this.hasMore,
  );

  @override
  List<Object?> get props => [query, scope, home, hits, loading, hasMore];
}
