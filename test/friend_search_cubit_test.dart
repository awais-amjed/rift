import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/api_response.dart';
import 'package:rift/data/classes/friend.dart';
import 'package:rift/data/classes/paged.dart';
import 'package:rift/data/enums/friendship_state.dart';
import 'package:rift/data/repositories/central_dm_repository.dart';
import 'package:rift/logic/cubits/friend_search/friend_search_cubit.dart';

Friend _friend(String handle) =>
    Friend(id: 'id-$handle', handle: handle, state: FriendshipState.friends);

/// Central's `search_friends`, answering from a fixed list of friends the way
/// the function does: a literal, case-free substring of the handle, in handle
/// order, paged on the handle.
class _Central extends CentralDmRepository {
  _Central(this.friends);

  final List<String> friends;
  final List<({String query, String? after})> asked = [];

  /// Answers held back until the test lets them go, to land them out of order.
  final Map<String, Completer<void>> held = {};
  bool fails = false;

  @override
  Future<APIResponse> searchFriends(
    String query, {
    String? after,
    int limit = 30,
  }) async {
    asked.add((query: query, after: after));
    final gate = held[query];
    if (gate != null) await gate.future;
    if (fails) return APIResponse.error('central is down');
    final q = query.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    final hits = [
      for (final handle in friends..sort())
        if (handle.contains(q) &&
            (after == null || handle.compareTo(after) > 0))
          handle,
    ];
    return APIResponse.success(
      Paged<Friend>(
        items: [for (final h in hits.take(limit)) _friend(h)],
        hasMore: hits.length > limit,
      ),
    );
  }
}

/// Searching your own friends by handle — the sidebar's "Find a friend or
/// chat" and the friends page's "Search your N friends". What these pin is
/// that typing costs one request per pause, that an answer to an older query
/// never replaces a newer one, and that a cleared field is back at rest.
void main() {
  test('one request per pause in typing, not one per keystroke', () {
    fakeAsync((async) {
      final central = _Central(['river', 'rio', 'noor']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('r');
      cubit.search('ri');
      cubit.search('riv');
      async.elapse(FriendSearchCubit.pause - const Duration(milliseconds: 1));
      expect(central.asked, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(central.asked.map((a) => a.query), ['riv']);
      expect(cubit.state.status, FriendSearchStatus.success);
      expect(cubit.state.results!.items.map((f) => f.handle), ['river']);
      unawaited(cubit.close());
    });
  });

  test('a slow answer to an older query never replaces a newer one', () {
    fakeAsync((async) {
      final central = _Central(['river', 'rio', 'noor'])
        ..held['ri'] = Completer<void>();
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('ri');
      async.elapse(FriendSearchCubit.pause);
      cubit.search('noor');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      expect(cubit.state.results!.items.map((f) => f.handle), ['noor']);

      central.held['ri']!.complete();
      async.flushMicrotasks();
      expect(cubit.state.query, 'noor');
      expect(cubit.state.results!.items.map((f) => f.handle), ['noor']);
      unawaited(cubit.close());
    });
  });

  test('clearing the field is back at rest, with nothing asked', () {
    fakeAsync((async) {
      final central = _Central(['river']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('riv');
      cubit.search('   ');
      async.elapse(FriendSearchCubit.pause * 2);
      async.flushMicrotasks();

      expect(central.asked, isEmpty);
      expect(cubit.state, const FriendSearchState());
      expect(cubit.state.searching, isFalse);
      unawaited(cubit.close());
    });
  });

  test('the next page resumes after the last handle shown', () {
    fakeAsync((async) {
      final central = _Central([for (var i = 0; i < 35; i++) 'fs_$i']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('fs_');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      final first = cubit.state.results!;
      expect(first.items, hasLength(30));
      expect(first.hasMore, isTrue);

      unawaited(cubit.loadMore());
      unawaited(cubit.loadMore()); // a second scroll frame asks nothing more
      async.flushMicrotasks();

      expect(central.asked.last.after, first.items.last.handle);
      expect(central.asked, hasLength(2));
      expect(cubit.state.results!.items, hasLength(35));
      expect(cubit.state.results!.hasMore, isFalse);
      unawaited(cubit.close());
    });
  });

  test('a change to the friends list asks the same question again', () {
    fakeAsync((async) {
      final central = _Central(['river']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('ri');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      expect(cubit.state.results!.items, hasLength(1));

      central.friends.add('rio');
      unawaited(cubit.refresh());
      async.flushMicrotasks();
      expect(cubit.state.results!.items.map((f) => f.handle), ['rio', 'river']);

      // Nothing typed, nothing to ask again.
      cubit.search('');
      unawaited(cubit.refresh());
      async.flushMicrotasks();
      expect(central.asked, hasLength(2));
      unawaited(cubit.close());
    });
  });

  test('a failed search says so rather than claiming nobody matched', () {
    fakeAsync((async) {
      final central = _Central(['river'])..fails = true;
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('ri');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();

      expect(cubit.state.status, FriendSearchStatus.failure);
      expect(cubit.state.results, isNull);
      unawaited(cubit.close());
    });
  });
  test('no page is asked for a list that a newer search is replacing', () {
    fakeAsync((async) {
      final central = _Central([for (var i = 0; i < 35; i++) 'a_$i', 'zb']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('a_');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      expect(cubit.state.results!.hasMore, isTrue);

      // Typed over results that had more: the footer still shows until the
      // new answer lands, and asking it now would page the old list with
      // the new words.
      cubit.search('zb');
      unawaited(cubit.loadMore());
      async.flushMicrotasks();
      expect(central.asked, hasLength(1));

      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      expect(cubit.state.results!.items.map((f) => f.handle), ['zb']);
      unawaited(cubit.close());
    });
  });

  test('a page that fails says so, and is asked again only on retry', () {
    fakeAsync((async) {
      final central = _Central([for (var i = 0; i < 35; i++) 'fs_$i']);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('fs_');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();

      central.fails = true;
      unawaited(cubit.loadMore());
      async.flushMicrotasks();
      expect(cubit.state.moreFailed, isTrue);
      expect(cubit.state.results!.items, hasLength(30));

      // The footer asks on every rebuild; a failed page is not asked again
      // by itself, or it would spin and fail for good.
      unawaited(cubit.loadMore());
      async.flushMicrotasks();
      expect(central.asked, hasLength(2));

      central.fails = false;
      unawaited(cubit.loadMore(retry: true));
      async.flushMicrotasks();
      expect(cubit.state.moreFailed, isFalse);
      expect(cubit.state.results!.items, hasLength(35));
      unawaited(cubit.close());
    });
  });

  test('a page still out for an older search does not hold up the new one', () {
    fakeAsync((async) {
      final central = _Central([
        for (var i = 0; i < 35; i++) 'fs_$i',
        for (var i = 0; i < 35; i++) 'gs_$i',
      ]);
      final cubit = FriendSearchCubit(repo: central);

      cubit.search('fs_');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      central.held['fs_'] = Completer<void>();
      unawaited(cubit.loadMore()); // stuck on a slow connection

      cubit.search('gs_');
      async.elapse(FriendSearchCubit.pause);
      async.flushMicrotasks();
      final shown = cubit.state.results!;
      expect(shown.hasMore, isTrue);

      unawaited(cubit.loadMore());
      async.flushMicrotasks();
      expect(central.asked.last, (
        query: 'gs_',
        after: shown.items.last.handle,
      ));
      expect(cubit.state.results!.items, hasLength(35));

      central.held['fs_']!.complete();
      async.flushMicrotasks();
      expect(cubit.state.query, 'gs_');
      expect(cubit.state.results!.items, hasLength(35));
      unawaited(cubit.close());
    });
  });
}
