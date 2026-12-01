#import "RiftNative.h"

#import "RiftStreamTexture.h"

void RiftNativeRegister(FlutterViewController *controller) {
  // One line per piece, each registering on its own registrar.
  [RiftStreamTexture registerWithRegistrar:
      [controller registrarForPlugin:@"RiftStreamTexture"]];
}
