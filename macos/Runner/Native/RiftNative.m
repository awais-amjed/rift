#import "RiftNative.h"

#import "RiftMicBadge.h"
#import "RiftWindowSeen.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // One line per piece, each registering on its own registrar.
  [RiftWindowSeen registerWithRegistrar:
      [controller registrarForPlugin:@"RiftWindowSeen"]];
  [RiftMicBadge registerWithRegistrar:
      [controller registrarForPlugin:@"RiftMicBadge"]];
}
