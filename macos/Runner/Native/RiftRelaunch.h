#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// Rift starting itself again, on `rift/relaunch` (AppRestart in Dart).
///
/// Some things a Mac decides only when an app starts: Input Monitoring given
/// to a running Rift reaches it only after a restart (Dec 2 2026). `relaunch`
/// starts a helper that waits for this copy to quit and then opens the app
/// again through Launch Services, as a start from the Dock; Dart then quits.
/// The helper waits because a second copy would hand its start to this one
/// and exit (RiftSingleInstance.h).
@interface RiftRelaunch : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
