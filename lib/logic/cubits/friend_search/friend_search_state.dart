part of 'friend_search_cubit.dart';

enum FriendSearchStatus { initial, loading, success, failure }

/// One search field's question and central's answer to it.
class FriendSearchState extends Equatable {
  /// What was typed, trimmed. Empty is a field at rest.
  final String query;

  final FriendSearchStatus status;

  /// The friends that match, once central has answered. Null before then
  /// and after a failure, which are not the same as "nobody matched".
  final Paged<Friend>? results;

  /// Whether the last next page failed. The list's end then offers a retry
  /// instead of the loading footer, which asks on every rebuild and would
  /// otherwise spin for good over a page that never comes.
  final bool moreFailed;

  const FriendSearchState({
    this.query = '',
    this.status = FriendSearchStatus.initial,
    this.results,
    this.moreFailed = false,
  });

  /// Whether the field holds a question — what swaps the surface under it
  /// from its usual list to the results.
  bool get searching => query.isNotEmpty;

  FriendSearchState copyWith({Paged<Friend>? results, bool? moreFailed}) =>
      FriendSearchState(
        query: query,
        status: status,
        results: results ?? this.results,
        moreFailed: moreFailed ?? this.moreFailed,
      );

  @override
  List<Object?> get props => [query, status, results, moreFailed];
}
