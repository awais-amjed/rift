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
}
