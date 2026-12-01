// The Mac runner's own native pieces: the rift/... channels the Linux and
// Windows runners answer, written in Objective-C so they can be checked on
// Linux (scripts/macos/check_native.sh). Every file in this folder is built
// into the app without touching the Xcode project: the folder is a
// synchronized group.
//
// This is also the Swift bridging header (Configs/AppInfo.xcconfig), so it
// declares only what Swift calls.
#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// Registers each piece on the window's engine, after the plugins. A new
/// piece adds its one line to RiftNative.m.
void RiftNativeRegister(FlutterViewController *controller);

NS_ASSUME_NONNULL_END
