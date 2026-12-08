import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/share_about.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';

/// The toast for somebody in your call starting a share (#24).
void main() {
  test('says what the share shows, and its sound', () {
    final notice = shareStartedNotice(
      name: 'Ada',
      about: const ShareAbout(
        kind: ShareAboutKind.game,
        name: 'Counter-Strike 2',
        sound: true,
      ),
    );
    expect(notice.title, 'Ada started sharing');
    expect(notice.message, 'Playing Counter-Strike 2 · With sound');
  });

  test('without sound, only what it shows', () {
    final notice = shareStartedNotice(
      name: 'Ada',
      about: const ShareAbout(kind: ShareAboutKind.screen, sound: false),
    );
    expect(notice.message, 'Entire Screen');
  });

  test('with nothing readable, only that they started', () {
    final notice = shareStartedNotice(name: 'Ada', about: null);
    expect(notice.title, 'Ada started sharing');
    expect(notice.message, 'Their screen');
  });
}
