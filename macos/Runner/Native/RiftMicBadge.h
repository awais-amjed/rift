#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// The mic on Rift's Dock icon while people in the call can hear the person
/// (MicBadgeListener in Dart says when, on `rift/mic_badge`), as the Windows
/// runner puts one on the taskbar button: the app's icon with a green mic in
/// its corner. Drawn into the Dock tile rather than as its badge label, which
/// is text and reads as a count of unread things.
@interface RiftMicBadge : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
