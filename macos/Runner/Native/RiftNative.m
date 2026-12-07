#import "RiftNative.h"

#import "RiftAudioProcessing.h"
#import "RiftKeyHook.h"
#import "RiftLoginItem.h"
#import "RiftMicAccess.h"
#import "RiftMicBadge.h"
#import "RiftQuit.h"
#import "RiftRelaunch.h"
#import "RiftSingleInstance.h"
#import "RiftStreamTexture.h"
#import "RiftWindowSeen.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // The noise filter and clip tap on flutter_webrtc's audio processing.
  rift_audio_processing_install();
  // One line per piece, each registering on its own registrar.
  [RiftWindowSeen registerWithRegistrar:
      [controller registrarForPlugin:@"RiftWindowSeen"]];
  [RiftMicBadge registerWithRegistrar:
      [controller registrarForPlugin:@"RiftMicBadge"]];
  [RiftMicAccess registerWithRegistrar:
      [controller registrarForPlugin:@"RiftMicAccess"]];
  [RiftSingleInstance registerWithRegistrar:
      [controller registrarForPlugin:@"RiftSingleInstance"]];
  [RiftLoginItem registerWithRegistrar:
      [controller registrarForPlugin:@"RiftLoginItem"]];
  [RiftStreamTexture registerWithRegistrar:
      [controller registrarForPlugin:@"RiftStreamTexture"]];
  [RiftKeyHook registerWithRegistrar:
      [controller registrarForPlugin:@"RiftKeyHook"]];
  [RiftRelaunch registerWithRegistrar:
      [controller registrarForPlugin:@"RiftRelaunch"]];
  [RiftQuit registerWithRegistrar:
      [controller registrarForPlugin:@"RiftQuit"]];
}
