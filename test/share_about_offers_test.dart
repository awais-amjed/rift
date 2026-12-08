import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/services/share_about_offers.dart';

/// Where each member's share text is taken from (#24).
///
/// The voice list's `here` broadcasts say whose they are in their payload,
/// and any member of the server may send one, so a member holding the
/// channel's key could seal a text for somebody else's share and broadcast it
/// as theirs (review, Dec 8 2026). For a person in this device's own call,
/// what their connections carry is the only word: nothing they carry is
/// nothing, whatever the list says.

class _Connection extends Fake implements Participant {
  _Connection(this.identity, [String? about]) {
    if (about != null) held['about'] = about;
  }

  @override
  final String identity;

  final Map<String, String> held = {};

  @override
  UnmodifiableMapView<String, String> get attributes =>
      UnmodifiableMapView(held);

  @override
  List<TrackPublication> get videoTrackPublications => const [];
}

LiveKitState _call(List<Participant> participants, {String server = 's1'}) =>
    LiveKitState(
      currentChannelId: 'voice',
      currentServerId: server,
      connectionState: LiveKitConnectionState.connected,
    ).copyWith(participants: participants);

void main() {
  test('a sharer in the call is read off their share connection', () {
    final state = _call([
      _Connection('ann~dev'),
      _Connection('ann~dev_screenshare', 'a1.1.iv.ct'),
    ]);
    expect(ShareAboutOffers.ofCall(state, serverId: 's1'), {
      'ann': (channelId: 'voice', sealed: 'a1.1.iv.ct'),
    });
  });

  test('a person in the call carrying nothing says nothing, for the list '
      'not to speak for them', () {
    final state = _call([_Connection('bob~dev')]);
    expect(ShareAboutOffers.ofCall(state, serverId: 's1'), {
      'bob': (channelId: 'voice', sealed: ''),
    });
  });

  test('a call on another server offers nothing', () {
    final state = _call([_Connection('bob~dev')], server: 's2');
    expect(ShareAboutOffers.ofCall(state, serverId: 's1'), isEmpty);
  });
}
