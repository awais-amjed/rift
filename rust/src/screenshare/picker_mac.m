// Hears what Apple's share picker answers a new capture, for
// `picker_mac.rs`. libwebrtc's ScreenCaptureKit capturer puts the picker up
// and listens to it itself, but tells Rift only that the capture failed for
// good, whatever the picker said; this listens beside it.
//
// Objective-C rather than Rust bindings: one small observer against one
// Apple API, which `scripts/macos/check_native.sh` syntax-checks on Linux.
// build.rs compiles it with ARC for macOS only.

#import <Foundation/Foundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <os/lock.h>
#include <stdint.h>

// What the picker answered: `picker_mac.rs` reads the same numbers.
enum {
  RiftPickerPicked = 0,
  RiftPickerCancelled = 1,
  RiftPickerFailed = 2,
};

typedef void (*RiftPickerAnswered)(const void *context, int32_t answer,
                                   const char *why);

API_AVAILABLE(macos(14.0))
@interface RiftPickerWatch : NSObject <SCContentSharingPickerObserver>
- (instancetype)initWithContext:(const void *)context
                       answered:(RiftPickerAnswered)answered;
// After this returns no answer reaches Rust, even one the picker is
// delivering on another thread at the time.
- (void)forget;
@end

@implementation RiftPickerWatch {
  os_unfair_lock _lock;
  const void *_context;
  RiftPickerAnswered _answered;
}

- (instancetype)initWithContext:(const void *)context
                       answered:(RiftPickerAnswered)answered {
  self = [super init];
  if (self) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _context = context;
    _answered = answered;
  }
  return self;
}

- (void)forget {
  os_unfair_lock_lock(&_lock);
  _answered = NULL;
  _context = NULL;
  os_unfair_lock_unlock(&_lock);
}

- (void)tell:(int32_t)answer why:(NSString *)why {
  os_unfair_lock_lock(&_lock);
  if (_answered) {
    _answered(_context, answer, why.UTF8String);
  }
  os_unfair_lock_unlock(&_lock);
}

// A new capture's picker is presented for no stream yet (libwebrtc's
// `EnsureVisible`); one for a stream already running is the menu bar's,
// asked to change what that stream shows, and is libwebrtc's to follow.

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
         didUpdateWithFilter:(SCContentFilter *)filter
                   forStream:(SCStream *)stream {
  if (stream == nil) {
    [self tell:RiftPickerPicked why:nil];
  }
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
          didCancelForStream:(SCStream *)stream {
  if (stream == nil) {
    [self tell:RiftPickerCancelled why:nil];
  }
}

- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
  NSString *why = [NSString
      stringWithFormat:@"%@ %ld: %@", error.domain, (long)error.code,
                       error.localizedDescription];
  [self tell:RiftPickerFailed why:why];
}

@end

// Starts listening to the app's picker, or returns NULL where there is none
// (before macOS 14, which Rift does not run on). Every answer goes to
// `answered` with `context` until `rift_picker_watch_stop`.
//
// It also takes macOS's own way to change what is shared out of the stream
// libwebrtc is about to start: the menu bar's Change Shared Content and Add
// Windows. libwebrtc followed the new content into the stream it had, so a
// window changed for the screen went out shrunk into the window's shape,
// between bars, and choosing the screen there had macOS ask for Screen
// Recording (Dec 2 2026). Rift's own Switch starts a new capture at the new
// content's size, and Rift's own stream turns the menu bar's off too
// (`sck_capture.m`). libwebrtc keeps the picker's default configuration and
// sets only its modes, so this, before the capturer starts, holds.
void *rift_picker_watch_start(const void *context,
                              RiftPickerAnswered answered) {
  if (@available(macOS 14.0, *)) {
    @autoreleasepool {
      SCContentSharingPicker *picker = SCContentSharingPicker.sharedPicker;
      SCContentSharingPickerConfiguration *config = picker.defaultConfiguration;
      config.allowsChangingSelectedContent = NO;
      picker.defaultConfiguration = config;
      RiftPickerWatch *watch =
          [[RiftPickerWatch alloc] initWithContext:context answered:answered];
      [picker addObserver:watch];
      return (__bridge_retained void *)watch;
    }
  }
  return NULL;
}

// Stops listening and lets go of the watch. Once it returns, `answered` is
// never called again with the context it was started with.
void rift_picker_watch_stop(void *handle) {
  if (handle == NULL) {
    return;
  }
  if (@available(macOS 14.0, *)) {
    @autoreleasepool {
      RiftPickerWatch *watch = (__bridge_transfer RiftPickerWatch *)handle;
      [watch forget];
      [SCContentSharingPicker.sharedPicker removeObserver:watch];
    }
  }
}
