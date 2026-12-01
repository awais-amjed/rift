#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether anybody can see Rift's window, on `rift/window_seen`, as the Linux
/// and Windows runners answer it (AppSeenListener in Dart): false while it is
/// minimised, hidden, closed, on another Space, or wholly covered by other
/// windows, which macOS works out itself (the window's occlusion state).
@interface RiftWindowSeen : NSObject <FlutterPlugin, FlutterStreamHandler>
@end

NS_ASSUME_NONNULL_END
