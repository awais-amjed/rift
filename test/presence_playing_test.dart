import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/cubits/channel_presence/channel_presence_cubit.dart';

/// What each member's presence entry says they are playing (#25). Which
/// entries may say it is `signed_game_test.dart`'s.
void main() {
  test('a state differing only in who plays what is a new state', () {
    expect(
      const ChannelPresenceState(playing: {'a': 'CS2'}),
      isNot(const ChannelPresenceState()),
    );
    expect(
      const ChannelPresenceState(playing: {'a': 'CS2'}),
      const ChannelPresenceState(playing: {'a': 'CS2'}),
    );
  });
}
