import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/host_platform.dart';

void main() {
  // Windows builds capture a share on the GPU by default, so the switch to
  // turn it off must be there.
  test(
    'the GPU capture switch is offered on Windows',
    () => expect(HostPlatform.capturesShareOnGpu, isTrue),
    skip: !Platform.isWindows,
  );

  // A Mac encodes H264 and H265 on VideoToolbox, from pictures it captures
  // on the GPU, so the codec is offered only where that encoder opens and the
  // switch to capture from memory is there.
  test(
    'a Mac encodes H264 on the GPU only and offers GPU capture',
    () {
      expect(HostPlatform.encodesH264OnGpuOnly, isTrue);
      expect(HostPlatform.capturesShareOnGpu, isTrue);
    },
    skip: !Platform.isMacOS,
  );

  // ScreenCaptureKit lists a picker's placeholder, not the Mac's screens, so
  // the share is picked in Apple's own picker (owner, Dec 1 2026).
  test(
    'a Mac picks what to share in Apple\'s picker',
    () => expect(HostPlatform.picksShareSourceInApp, isFalse),
    skip: !Platform.isMacOS,
  );

  // The Rust library's CoreAudio module plays the cues and reads the mic test
  // on the device chosen in settings, and watches the devices, since WebRTC's
  // Mac module never reports the default moving (workstream A, Dec 1 2026).
  test('a Mac opens its own audio devices', () {
    expect(HostPlatform.playsCuesOnChosenOutput, isTrue);
    expect(HostPlatform.micTestReadsDevice, isTrue);
    expect(HostPlatform.micTestPlaysBack, isTrue);
    expect(HostPlatform.watchesAudioDevicesItself, isTrue);
    // WebRTC's "default" entry follows the system, so nothing by hand.
    expect(HostPlatform.listsDefaultAudioDevice, isTrue);
    expect(HostPlatform.followsDefaultAudioDeviceByHand, isFalse);
  }, skip: !Platform.isMacOS);

  // AVFoundation tells a file's format by its name, and the soundboard's
  // cache names its files by a hash, so the Mac plays every clip through the
  // Rust library (Dec 1 2026).
  test(
    'only a Mac plays every soundboard clip through Rust',
    () => expect(HostPlatform.playsSoundboardOnlyThroughRust, Platform.isMacOS),
  );

  // A Mac app runs on with its window closed, so Rift's own quit ends the
  // app there; elsewhere closing the window is what ends it.
  test(
    'only a Mac keeps running with the window closed',
    () => expect(HostPlatform.keepsRunningWithWindowClosed, Platform.isMacOS),
  );

  // Mac users reach for the traffic lights; Rift draws its own elsewhere.
  test(
    'only a Mac keeps the system\'s window buttons',
    () => expect(HostPlatform.drawsSystemWindowButtons, Platform.isMacOS),
  );

  // The noise filter and the clip tap are on flutter_webrtc's audio
  // processing there (native/noise_filter, workstream B, Dec 1 2026).
  test(
    'a Mac clips calls',
    () => expect(HostPlatform.clipsCalls, isTrue),
    skip: !Platform.isMacOS,
  );

  // A Mac share's sound is ScreenCaptureKit's audio of what Apple's picker
  // chose, so there is nothing to pick by hand; the sound share has no pick
  // to follow and stays off (workstream C, Dec 1 2026).
  test('a Mac share carries the sound of what was picked', () {
    expect(HostPlatform.capturesSystemAudio, isTrue);
    expect(HostPlatform.picksShareAudioSource, isFalse);
    expect(HostPlatform.listsAudioSourcesByProcess, isFalse);
    expect(HostPlatform.matchesWindowSound, isFalse);
    expect(HostPlatform.sharesSoundAlone, isFalse);
  }, skip: !Platform.isMacOS);

  // Turning the screen share's sound on for the Mac must not turn the sound
  // share on with it.
  test('the sound share follows its own getter', () {
    expect(
      HostPlatform.sharesSoundAlone,
      Platform.isWindows || Platform.isLinux,
    );
  });
}
