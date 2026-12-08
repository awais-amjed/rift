import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/member_page.dart';
import 'package:rift/data/classes/server_member.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/services/member_names.dart';

/// The voice list names people from the member list, never from presence,
/// where anybody can write any name under anybody's id (signed presence).
void main() {
  ServerMember member(String id, String name) =>
      ServerMember.fromJson({'id': id, 'username': id, 'display_name': name});

  test('names come from the member rows', () {
    final state = ServerMembersState(
      known: {'a': member('a', 'Alice')},
      bots: [member('b', 'Botty')],
    );
    expect(MemberNames.of(state), {'a': 'Alice', 'b': 'Botty'});
  });

  test('an unchanged list gives the same map', () {
    final state = ServerMembersState(known: {'a': member('a', 'Alice')});
    final first = MemberNames.of(state);
    expect(
      identical(
        MemberNames.of(state.copyWith(loading: true), previous: first),
        first,
      ),
      isTrue,
    );
  });

  test('a renamed member gives a new map', () {
    final first = MemberNames.of(
      ServerMembersState(known: {'a': member('a', 'Alice')}),
    );
    final next = MemberNames.of(
      ServerMembersState(known: {'a': member('a', 'Alicia')}),
      previous: first,
    );
    expect(next, {'a': 'Alicia'});
  });

  test('a page of people names them too', () {
    final state = ServerMembersState(
      people: MemberPage(members: [member('c', 'Cara')], hasMore: false),
    );
    expect(MemberNames.of(state), {'c': 'Cara'});
  });
}
