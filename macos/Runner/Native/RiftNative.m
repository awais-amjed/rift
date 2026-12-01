#import "RiftNative.h"

#import "RiftAudioProcessing.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // One line per piece, each registering on its own registrar:
  //   [RiftWindowSeen registerWithRegistrar:
  //       [controller registrarForPlugin:@"RiftWindowSeen"]];
  rift_audio_processing_install();
  (void)controller;
}
