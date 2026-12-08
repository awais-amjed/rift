import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/cubits/channel_presence/channel_presence_cubit.dart';
import 'package:rift/logic/services/activity_status.dart';

/// What each member's presence entry says they are playing (#25).
void main() {
  test('read from the entries that say one, and only from them', () {
    expect(
      ActivityStatus.playingIn([
        {'userId': 'a', 'displayName': 'A', 'playing': 'CS2'},
        {'userId': 'b', 'displayName': 'B'},
        {'userId': 'c', 'displayName': 'C', 'playing': 7},
        {'displayName': 'D', 'playing': 'Dota 2'},
      ]),
      {'a': 'CS2'},
    );
  });

  test('a long one is cut, a padded one trimmed', () {
    final read = ActivityStatus.playingIn([
      {'userId': 'a', 'playing': 'x' * 500},
      {'userId': 'b', 'playing': '  Dota 2\n'},
    ]);
    expect(read['a']!.length, ActivityStatus.maxLength);
    expect(read['b'], 'Dota 2');
  });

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
