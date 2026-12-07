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

/// Before the engine starts: NO when another copy is running on this
/// profile and has taken this start over (RiftSingleInstance.h), and this
/// one is to exit.
BOOL RiftClaimSingleInstance(void);

/// The app delegate's answer to a quit: Later, until Dart has done its work
/// (RiftQuit.h).
NSApplicationTerminateReply RiftShouldTerminate(void);

NS_ASSUME_NONNULL_END
