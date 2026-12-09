import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';

void main() {
  test('copyWith keeps the signing keys', () {
    final state = ServerMembersState(signingKeys: const {'a': 'ka'});
    expect(state.copyWith(loading: true).signingKeys, {'a': 'ka'});
  });

  test('signing keys are part of equality', () {
    expect(
      ServerMembersState(signingKeys: const {'a': 'ka'}),
      isNot(ServerMembersState()),
    );
  });
}
