// Push-to-talk and the call shortcuts from any app: the Mac's side of
// rift/ptt_keys and rift/ptt_hooks, which the Windows runner answers with its
// low-level hooks (windows/runner/global_key_hook.cpp) and Dart reads in
// lib/logic/ptt/key_hook.dart.
//
// A listen-only CGEventTap per kind, keyboard and mouse buttons, on a thread
// of its own. It never changes or holds back an event: it only hears them,
// which needs Input Monitoring and nothing more. The taps are made only once
// the user has allowed that, so macOS never asks before Rift does.
#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

@interface RiftKeyHook : NSObject <FlutterPlugin, FlutterStreamHandler>
@end

NS_ASSUME_NONNULL_END
