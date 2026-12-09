import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/channel_presence/channel_presence_cubit.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';

/// A sign-in key arriving is not presence answering: before the first sync,
/// nobody may be drawn offline for it (signed presence).
void main() {
  test('a key before presence answers leaves online unknown', () async {
    final presence = ChannelPresenceCubit(
      livekitCubit: _StubLiveKitCubit(const LiveKitState()),
      session: SessionRepository(),
      serverId: 's1',
    );
    final keys = StreamController<Map<String, String>>();
    presence.watchKeys(keys.stream, initial: const {});
    keys.add(const {'u1': 'key'});
    await pumpEventQueue();
    expect(presence.state.onlineKnown, isFalse);
    await keys.close();
    await presence.close();
  });
}

class _StubLiveKitCubit extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubLiveKitCubit(super.initial);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
