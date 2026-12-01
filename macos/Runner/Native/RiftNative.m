#import "RiftNative.h"

#import "RiftLoginItem.h"
#import "RiftMicBadge.h"
#import "RiftSingleInstance.h"
#import "RiftWindowSeen.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // One line per piece, each registering on its own registrar.
  [RiftWindowSeen registerWithRegistrar:
      [controller registrarForPlugin:@"RiftWindowSeen"]];
  [RiftMicBadge registerWithRegistrar:
      [controller registrarForPlugin:@"RiftMicBadge"]];
  [RiftSingleInstance registerWithRegistrar:
      [controller registrarForPlugin:@"RiftSingleInstance"]];
  [RiftLoginItem registerWithRegistrar:
      [controller registrarForPlugin:@"RiftLoginItem"]];
}
