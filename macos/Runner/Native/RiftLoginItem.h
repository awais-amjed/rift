#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// Starting Rift when the person logs in, on `rift/login_item` (LoginLaunch
/// in Dart), and keeping that start out of sight.
///
/// The login item is the app itself (`SMAppService.mainAppService`), the one
/// macOS lists in System Settings > General > Login Items. It is one per app
/// and takes no arguments, so `--minimized` cannot ride on it as it does on
/// Linux and Windows: the runner keeps the choice in its own defaults, and a
/// start that macOS says is a login item's stays hidden when it is set. A
/// start with `--minimized` stays hidden too.
///
/// The window is not shown by the nib (MainMenu.xib); this shows it once
/// launching is done unless the start stays hidden, and answers Dart's
/// `startedHidden` then.
@interface RiftLoginItem : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
