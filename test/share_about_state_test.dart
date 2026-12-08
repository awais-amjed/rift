import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';

/// What a share shows never reached anybody in the call (#24, found driving
/// it Dec 8 2026).
///
/// A desktop's share connection joins first and sets its `about` attribute a
/// moment later. LiveKit changes the participant in place, so the state
/// emitted for the attribute held the same objects as before, compared equal,
/// and was dropped as no change: neither the call's tiles nor the sharer's
/// `here` broadcast ever saw it.

/// One connection, carrying whatever [attributes] holds right now, the way a
/// LiveKit participant does.
class _Connection extends Fake implements Participant {
  _Connection(this.identity);

  @override
  final String identity;

  final Map<String, String> held = {};

  @override
  UnmodifiableMapView<String, String> get attributes =>
      UnmodifiableMapView(held);

  @override
  List<TrackPublication> get videoTrackPublications => const [];
}

void main() {
  test('a share setting its about is a change to the call', () {
    final share = _Connection('user-1~dev_screenshare');
    final before = const LiveKitState().copyWith(participants: [share]);

    share.held['about'] = 'a1.1.iv.ct';
    final after = before.copyWith(participants: [share]);

    expect(after, isNot(before));
    expect(after.shareAbouts, {'user-1~dev_screenshare': 'a1.1.iv.ct'});
  });

  test('another attribute changing is not', () {
    final voice = _Connection('user-1~dev');
    final before = const LiveKitState().copyWith(participants: [voice]);

    voice.held['deafened'] = '1';
    final after = before.copyWith(participants: [voice]);

    expect(after, before);
  });

  test('an empty about is none', () {
    final share = _Connection('user-1~dev_screenshare')..held['about'] = '';
    final state = const LiveKitState().copyWith(participants: [share]);

    expect(state.shareAbouts, isEmpty);
  });
}
