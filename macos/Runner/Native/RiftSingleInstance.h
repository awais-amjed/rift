#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// One running copy per profile, as on Linux and Windows
/// (linux/runner/single_instance.h).
///
/// Opened from Finder, the Dock or a link, macOS already keeps one copy of an
/// app and hands it the link. A second process still starts when the program
/// is run directly or with `open -n`, as a profile copy is, and the second one
/// cannot have the profile the first holds (Hive's lock). So a start hands
/// over to the copy on its profile, which shows its window and takes the
/// start's `rift:` or joinrift.app link, and exits; copies on different
/// profiles run side by side.
///
/// The running copy listens on a socket in the user's temporary folder, named
/// for the bundle and the profile Dart resolves (RiftLaunch.h), and answers
/// each start: done, or quitting (Dart says so on `rift/single_instance` as
/// TrayService.quit begins), when the start waits for it to exit and runs as
/// the first.
@interface RiftSingleInstance : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
