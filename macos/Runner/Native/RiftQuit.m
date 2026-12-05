#import "RiftQuit.h"

#import "RiftNative.h"

// Rift's log, in the Rust library.
extern void rift_runner_log(const char *line);

// How long a quit waits for Dart: above the work's own limit
// (BeforeQuit.budget, 3 s), so that limit ends it first.
static const NSTimeInterval kQuitLimit = 5;

static FlutterMethodChannel *channel = nil;

// A quit answered Later and not yet let go on.
static BOOL waiting = NO;

// Dart has done its work and asked to quit (`quitNow`).
static BOOL done = NO;

static void LetQuit(void) {
  if (!waiting) return;
  waiting = NO;
  [NSApp replyToApplicationShouldTerminate:YES];
}

NSApplicationTerminateReply RiftShouldTerminate(void) {
  // Before the engine runs there is nothing to wait for.
  if (channel == nil || done) return NSTerminateNow;
  // A second quit while the first waits (Cmd+Q pressed again) is turned
  // down; the first goes on.
  if (waiting) return NSTerminateCancel;
  waiting = YES;
  [channel invokeMethod:@"quit"
              arguments:nil
                 result:^(id answer) {
                   LetQuit();
                 }];
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kQuitLimit * NSEC_PER_SEC)),
      dispatch_get_main_queue(), ^{
        if (!waiting) return;
        rift_runner_log("quit: Rift's work before quitting did not answer in time");
        LetQuit();
      });
  return NSTerminateLater;
}

@implementation RiftQuit

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  channel = [FlutterMethodChannel methodChannelWithName:@"rift/quit"
                                        binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:[[RiftQuit alloc] init] channel:channel];
}

// Rift's own quit, its work done. On the next turn of the run loop, not
// inside Dart's call: macOS's quit from inside one held Dart there while
// the quit waited for it, and then shut the engine down under it (SIGABRT
// in Dart_EnterIsolate, Dec 5 2026).
- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"quitNow"]) {
    done = YES;
    result(nil);
    dispatch_async(dispatch_get_main_queue(), ^{
      [NSApp terminate:nil];
    });
  } else {
    result(FlutterMethodNotImplemented);
  }
}

@end
