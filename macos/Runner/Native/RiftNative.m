#import "RiftNative.h"

#import "RiftKeyHook.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // One line per piece, each registering on its own registrar:
  //   [RiftWindowSeen registerWithRegistrar:
  //       [controller registrarForPlugin:@"RiftWindowSeen"]];
  [RiftKeyHook registerWithRegistrar:
      [controller registrarForPlugin:@"RiftKeyHook"]];
}
