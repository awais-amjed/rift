import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../data/classes/friend.dart';
import '../../../data/classes/paged.dart';
import '../../../data/repositories/central_dm_repository.dart';

part 'friend_search_state.dart';

/// Searching your own friends by handle, for one search field.
///
/// Ephemeral and one per field — the sidebar's and the friends page's each
/// hold their own, since each has its own words typed into it. The friends
/// themselves are not copied here: what this holds is the answer to one
/// question, and `FriendSearchScope` asks it again whenever the friends list
/// changes, so an answer never outlives the friendship it showed.
class FriendSearchCubit extends Cubit<FriendSearchState> {
  /// How long typing has to pause before central is asked.
  static const Duration pause = Duration(milliseconds: 250);

  final CentralDmRepository _repo;

  FriendSearchCubit({CentralDmRepository? repo})
    : _repo = repo ?? CentralDmRepository(),
      super(const FriendSearchState());

  Timer? _debounce;

  /// Bumped by every new question, so an answer to an older one — typing
  /// fires one per pause, and they can land out of order — is dropped.
  int _asking = 0;

  /// Which question a next page is out for. Keyed to the question rather
  /// than a plain flag, so a page still out for an older one neither holds
  /// up the new one's nor lands on it.
  int? _paging;

  /// What is typed. A blank field is back at rest at once, with nothing
  /// asked; anything else is asked after [pause].
  void search(String typed) {
    final query = typed.trim();
    if (query == state.query) return;
    _debounce?.cancel();
    _asking++;
    if (query.isEmpty) {
      emit(const FriendSearchState());
      return;
    }
    // The last answer stays up until this one lands: a list that blanked to
    // a spinner on every pause in typing would flicker under the reader.
    emit(
      FriendSearchState(
        query: query,
        status: FriendSearchStatus.loading,
        results: state.results,
      ),
    );
    _debounce = Timer(pause, () => unawaited(_ask(query)));
  }

  /// The same question again, now — after the friends list changed, so a
  /// removed friend leaves the results and a new one joins them. The results
  /// on screen stay until the new answer lands.
  Future<void> refresh() async {
    if (state.query.isEmpty) return;
    _debounce?.cancel();
    await _ask(state.query);
  }

  Future<void> _ask(String query) async {
    final asking = ++_asking;
    final response = await _repo.searchFriends(query);
    if (isClosed || asking != _asking) return;
    emit(
      response.success
          ? FriendSearchState(
              query: query,
              status: FriendSearchStatus.success,
              results: response.data as Paged<Friend>,
            )
          : FriendSearchState(query: query, status: FriendSearchStatus.failure),
    );
  }

  /// The next page, as the results are scrolled or their footer is shown.
  /// Safe on every scroll frame: a call while one is in flight, after the
  /// end, or while a newer question is on its way does nothing. A failed
  /// page is asked again only on [retry], since the footer asks on every
  /// rebuild and would fail for good on its own.
  Future<void> loadMore({bool retry = false}) async {
    final loaded = state.results;
    if (state.status != FriendSearchStatus.success ||
        loaded == null ||
        !loaded.hasMore ||
        _paging == _asking ||
        (state.moreFailed && !retry)) {
      return;
    }
    final asking = _asking;
    _paging = asking;
    if (state.moreFailed) emit(state.copyWith(moreFailed: false));
    final response = await _repo.searchFriends(
      state.query,
      after: loaded.items.last.handle,
    );
    if (_paging == asking) _paging = null;
    if (isClosed || asking != _asking) return;
    if (!response.success) {
      emit(state.copyWith(moreFailed: true));
      return;
    }
    final next = response.data as Paged<Friend>;
    emit(
      state.copyWith(
        results: Paged<Friend>(
          items: loaded.itemsWith(next),
          hasMore: next.hasMore,
        ),
      ),
    );
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    return super.close();
  }
}
