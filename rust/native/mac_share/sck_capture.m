// A Mac share on Rift's own stream: Apple's picker (SCContentSharingPicker)
// for what to share, then a ScreenCaptureKit stream of it whose pictures stay
// on IOSurfaces for VideoToolbox (vt_encoder.c). Driven from
// rust/src/screenshare/capture_sck.rs, which decides when a share runs here
// and when on libwebrtc's own capturer.
#include "mac_share.h"

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <stdlib.h>

void rift_mac_share_log(int32_t warning, const char *format, ...);

/// How long a start or a stop waits for ScreenCaptureKit to answer.
static const int64_t RiftSckWait = 5 * NSEC_PER_SEC;

/// Pictures ScreenCaptureKit keeps in flight: the processing thread holds the
/// newest and one waiting, the encoder's transfer one more, and the stream
/// needs one to draw into.
static const NSInteger RiftSckQueueDepth = 6;

// ── The picker ────────────────────────────────────────────────

struct RiftSckPicked {
  /// The SCContentFilter, held (CFBridgingRetain).
  void *filter;
};

static void rift_sck_take_down(id observer) API_AVAILABLE(macos(14.0));

API_AVAILABLE(macos(14.0))
@interface RiftSckPickObserver : NSObject <SCContentSharingPickerObserver>
@end

@implementation RiftSckPickObserver {
  RiftSckPickDone _done;
  void *_ctx;
  BOOL _answered;
}

- (instancetype)initWithDone:(RiftSckPickDone)done ctx:(void *)ctx {
  if ((self = [super init])) {
    _done = done;
    _ctx = ctx;
  }
  return self;
}

/// Whether the answer is still to give, marking it given.
- (BOOL)answer {
  @synchronized(self) {
    if (_answered) return NO;
    _answered = YES;
    return YES;
  }
}

- (void)finishWith:(RiftSckPicked *)picked error:(NSString *)error {
  if (![self answer]) {
    if (picked) rift_sck_picked_free(picked);
    return;
  }
  // Taken down on the main queue, where it was put up, before Rust hears the
  // answer: a failure there starts libwebrtc's capturer, which puts the same
  // picker up, and a switch queued behind it would turn that one off.
  RiftSckPickDone done = _done;
  void *ctx = _ctx;
  dispatch_async(dispatch_get_main_queue(), ^{
    rift_sck_take_down(self);
    done(ctx, picked, error.UTF8String);
  });
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
          didCancelForStream:(SCStream *)stream {
  // A stream's own picker (libwebrtc's) is none of this one's business.
  if (stream) return;
  [self finishWith:NULL error:nil];
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
         didUpdateWithFilter:(SCContentFilter *)filter
                   forStream:(SCStream *)stream {
  if (stream) return;
  RiftSckPicked *picked = calloc(1, sizeof *picked);
  if (!picked) {
    [self finishWith:NULL error:@"no memory for the picked content"];
    return;
  }
  picked->filter = (void *)CFBridgingRetain(filter);
  [self finishWith:picked error:nil];
}

- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
  [self finishWith:NULL
             error:[NSString stringWithFormat:@"Apple's picker did not open: %@",
                                              error.localizedDescription]];
}

/// Gives up waiting, with no answer.
- (void)abandon {
  [self answer];
}

@end

/// The picker's observer while it is up; touched on the main queue only.
static id rift_sck_observer;
/// Whether the picker was already on when Rift's was put up. Its `active` is
/// the whole app's switch, and libwebrtc's capturer keeps it on while one of
/// its own is running, so Rift turns it off only if it turned it on.
static BOOL rift_sck_was_active;

/// Lets go of `observer`'s picker. Main queue only.
static void rift_sck_take_down(id observer) API_AVAILABLE(macos(14.0)) {
  SCContentSharingPicker *picker = SCContentSharingPicker.sharedPicker;
  [picker removeObserver:observer];
  if (observer != rift_sck_observer) return;
  if (!rift_sck_was_active) picker.active = NO;
  rift_sck_observer = nil;
}

int32_t rift_sck_pick(int32_t windows, RiftSckPickDone done, void *ctx) {
  if (@available(macOS 14.0, *)) {
    RiftSckPickObserver *observer = [[RiftSckPickObserver alloc] initWithDone:done ctx:ctx];
    dispatch_async(dispatch_get_main_queue(), ^{
      SCContentSharingPicker *picker = SCContentSharingPicker.sharedPicker;
      if (rift_sck_observer) {
        // Rift's own, still up: what the switch was before it stays the answer.
        [rift_sck_observer abandon];
        [picker removeObserver:rift_sck_observer];
      } else {
        rift_sck_was_active = picker.active;
      }
      rift_sck_observer = observer;
      SCContentSharingPickerConfiguration *config = [[SCContentSharingPickerConfiguration alloc] init];
      config.allowedPickerModes = windows ? SCContentSharingPickerModeSingleWindow
                                          : SCContentSharingPickerModeSingleDisplay;
      // What is shared changes through Rift's own switch, which starts a new
      // capture, not under the running stream.
      config.allowsChangingSelectedContent = NO;
      picker.defaultConfiguration = config;
      [picker addObserver:observer];
      picker.active = YES;
      [picker presentPickerUsingContentStyle:windows ? SCShareableContentStyleWindow
                                                     : SCShareableContentStyleDisplay];
    });
    return 0;
  }
  return 1;
}

void rift_sck_pick_end(void) {
  if (@available(macOS 14.0, *)) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!rift_sck_observer) return;
      [rift_sck_observer abandon];
      rift_sck_take_down(rift_sck_observer);
    });
  }
}

void rift_sck_picked_size(const RiftSckPicked *picked, uint32_t *width, uint32_t *height) {
  *width = 0;
  *height = 0;
  if (@available(macOS 14.0, *)) {
    SCContentFilter *filter = (__bridge SCContentFilter *)picked->filter;
    CGRect rect = filter.contentRect;
    double scale = filter.pointPixelScale > 0 ? filter.pointPixelScale : 1.0;
    *width = (uint32_t)llround(rect.size.width * scale);
    *height = (uint32_t)llround(rect.size.height * scale);
  }
}

void rift_sck_picked_free(RiftSckPicked *picked) {
  if (!picked) return;
  if (picked->filter) CFRelease(picked->filter);
  free(picked);
}

// ── The stream ────────────────────────────────────────────────

@interface RiftSckOutput : NSObject <SCStreamOutput, SCStreamDelegate>
/// The stream and its configuration, to follow the content's size. Weak, since
/// the stream holds this output.
@property(nonatomic, weak) SCStream *stream;
@property(nonatomic, strong) SCStreamConfiguration *config;
/// Set once ScreenCaptureKit has stopped the stream itself (the window
/// closed, Stop Sharing), so the stop does not ask again and log its refusal.
@property(atomic) BOOL stoppedItself;
/// When the size was last written to the log: a dragged corner changes it
/// with every picture.
@property(atomic) CFAbsoluteTime sizeLogged;
@end

@implementation RiftSckOutput {
  RiftSckFrame _frame;
  RiftSckStopped _stopped;
  void *_ctx;
  /// Cleared by a stop, under the lock every call into Rust holds, so none
  /// comes after the stop returns.
  BOOL _alive;
}

- (instancetype)initWithFrame:(RiftSckFrame)frame stopped:(RiftSckStopped)stopped ctx:(void *)ctx {
  if ((self = [super init])) {
    _frame = frame;
    _stopped = stopped;
    _ctx = ctx;
    _alive = YES;
  }
  return self;
}

- (void)end {
  @synchronized(self) {
    _alive = NO;
  }
}

/// Whether a sample carries a new picture: ScreenCaptureKit also sends one
/// for each refresh the content did not change in (idle), and for a blank or
/// suspended display, with nothing to show.
static BOOL rift_sck_has_picture(CMSampleBufferRef sample) {
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
  if (!attachments || CFArrayGetCount(attachments) == 0) return YES;
  NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(attachments, 0);
  NSNumber *status = info[SCStreamFrameInfoStatus];
  if (!status) return YES;
  SCFrameStatus value = (SCFrameStatus)status.integerValue;
  return value == SCFrameStatusComplete || value == SCFrameStatusStarted;
}

/// The content's own size in pixels, from what ScreenCaptureKit says of a
/// picture: where in it the content was drawn (points), how much it was
/// scaled to fit, and the display's pixels per point. NO when it says none.
static BOOL rift_sck_content_size(CMSampleBufferRef sample, uint32_t *width, uint32_t *height) {
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
  if (!attachments || CFArrayGetCount(attachments) == 0) return NO;
  NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(attachments, 0);
  CFDictionaryRef rect_info = (__bridge CFDictionaryRef)info[SCStreamFrameInfoContentRect];
  NSNumber *content_scale = info[SCStreamFrameInfoContentScale];
  NSNumber *scale_factor = info[SCStreamFrameInfoScaleFactor];
  CGRect rect;
  if (!rect_info || !content_scale || !scale_factor ||
      !CGRectMakeWithDictionaryRepresentation(rect_info, &rect)) {
    return NO;
  }
  double fitted = content_scale.doubleValue > 0 ? content_scale.doubleValue : 1.0;
  double pixels = scale_factor.doubleValue > 0 ? scale_factor.doubleValue : 1.0;
  *width = (uint32_t)llround(rect.size.width / fitted * pixels);
  *height = (uint32_t)llround(rect.size.height / fitted * pixels);
  return YES;
}

/// Asks for pictures the content's size once it changes. ScreenCaptureKit
/// keeps the size the stream was started with: a window made bigger came
/// scaled down, and one made smaller at its own size in the top-left corner,
/// black right of it and below. At the content's own size, each picture is
/// fitted and centred as on every other platform (`frames::fit`). Pictures
/// already drawn come at the old size until the change takes.
- (void)follow:(CMSampleBufferRef)sample {
  uint32_t width = 0;
  uint32_t height = 0;
  if (!rift_sck_content_size(sample, &width, &height) || width < 2 || height < 2) return;
  SCStream *stream = self.stream;
  SCStreamConfiguration *config = self.config;
  if (!stream || !config) return;
  @synchronized(config) {
    if (config.width == width && config.height == height) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - self.sizeLogged >= 1.0) {
      self.sizeLogged = now;
      rift_mac_share_log(0, "ScreenCaptureKit: the content is now %ux%u (was %zux%zu)", width,
                         height, config.width, config.height);
    }
    config.width = width;
    config.height = height;
    [stream updateConfiguration:config
              completionHandler:^(NSError *error) {
                if (error) {
                  rift_mac_share_log(1, "ScreenCaptureKit kept its size: %s",
                                       error.localizedDescription.UTF8String ?: "no reason");
                }
              }];
  }
}

- (void)stream:(SCStream *)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sample
                   ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
  if (!rift_sck_has_picture(sample)) return;
  [self follow:sample];
  CVImageBufferRef picture = CMSampleBufferGetImageBuffer(sample);
  if (!picture) return;
  @synchronized(self) {
    if (_alive) _frame(_ctx, picture);
  }
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
  self.stoppedItself = YES;
  const char *why = error.localizedDescription.UTF8String;
  @synchronized(self) {
    if (_alive) _stopped(_ctx, why ? why : "the stream stopped");
  }
}

@end

@interface RiftSckStreamBox : NSObject
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) SCStreamConfiguration *config;
@property(nonatomic, strong) RiftSckOutput *output;
@end

@implementation RiftSckStreamBox
@end

static CMTime rift_sck_interval(int32_t max_fps) {
  return CMTimeMake(1, max_fps > 0 ? max_fps : 1);
}

/// Waits for a completion handler's error, `nil` for none; says in `timed_out`
/// whether it never came.
static NSError *rift_sck_wait(void (^start)(void (^)(NSError *)), BOOL *timed_out) {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block NSError *failed = nil;
  start(^(NSError *error) {
    failed = error;
    dispatch_semaphore_signal(done);
  });
  *timed_out = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, RiftSckWait)) != 0;
  return failed;
}

RiftSckStream *rift_sck_start(const RiftSckPicked *picked, int32_t max_fps, int32_t cursor,
                              RiftSckFrame frame, RiftSckStopped stopped, void *ctx,
                              char *error, size_t error_len) {
  if (@available(macOS 14.0, *)) {
    SCContentFilter *filter = (__bridge SCContentFilter *)picked->filter;
    uint32_t width = 0;
    uint32_t height = 0;
    rift_sck_picked_size(picked, &width, &height);
    if (width < 2 || height < 2) {
      snprintf(error, error_len, "the picked content has no size (%ux%u)", width, height);
      return NULL;
    }
    SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
    config.width = width;
    config.height = height;
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.minimumFrameInterval = rift_sck_interval(max_fps);
    config.showsCursor = cursor != 0;
    config.queueDepth = RiftSckQueueDepth;
    // A window resized during the share is followed (`follow:`); until the
    // new size takes, it stays inside the picture.
    config.scalesToFit = YES;
    config.preservesAspectRatio = YES;
    config.capturesAudio = NO;
    // Left alone it is the display's, Display P3 on most Macs, which the raw
    // feed would read as sRGB (`argb_to_i420`) and the colours go flat when a
    // share steps to VP9 on the CPU.
    config.colorSpaceName = kCGColorSpaceSRGB;

    RiftSckOutput *output = [[RiftSckOutput alloc] initWithFrame:frame stopped:stopped ctx:ctx];
    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:output];
    output.stream = stream;
    output.config = config;
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_queue_t queue = dispatch_queue_create("app.rift.share-capture", attr);
    NSError *failed = nil;
    if (![stream addStreamOutput:output
                            type:SCStreamOutputTypeScreen
              sampleHandlerQueue:queue
                           error:&failed]) {
      snprintf(error, error_len, "ScreenCaptureKit took no output: %s",
               failed.localizedDescription.UTF8String ?: "no reason given");
      return NULL;
    }
    BOOL timed_out = NO;
    // A start that answers after Rift gave up on it is stopped there: it
    // would capture, with the sharing indicator on, beside the capturer Rust
    // falls back to. The handler holds the stream till then.
    __block BOOL gave_up = NO;
    failed = rift_sck_wait(
        ^(void (^done)(NSError *)) {
          [stream startCaptureWithCompletionHandler:^(NSError *started) {
            BOOL late;
            @synchronized(output) {
              late = gave_up;
            }
            if (late && !started) [stream stopCaptureWithCompletionHandler:nil];
            done(started);
          }];
        },
        &timed_out);
    if (timed_out) {
      @synchronized(output) {
        gave_up = YES;
      }
      // In case it started between the wait and the line above.
      [stream stopCaptureWithCompletionHandler:nil];
    }
    if (failed || timed_out) {
      [output end];
      snprintf(error, error_len, "ScreenCaptureKit did not start: %s",
               timed_out ? "no answer" : (failed.localizedDescription.UTF8String ?: "no reason"));
      [stream removeStreamOutput:output type:SCStreamOutputTypeScreen error:nil];
      return NULL;
    }
    RiftSckStreamBox *box = [[RiftSckStreamBox alloc] init];
    box.stream = stream;
    box.config = config;
    box.output = output;
    rift_mac_share_log(0, "ScreenCaptureKit: %ux%u at most %d fps", width, height, (int)max_fps);
    return (RiftSckStream *)CFBridgingRetain(box);
  }
  snprintf(error, error_len, "Rift's own capture needs macOS 14");
  return NULL;
}

void rift_sck_set_fps(RiftSckStream *handle, int32_t max_fps) {
  RiftSckStreamBox *box = (__bridge RiftSckStreamBox *)(void *)handle;
  // The capture queue changes the size under the same lock (`follow:`).
  @synchronized(box.config) {
    box.config.minimumFrameInterval = rift_sck_interval(max_fps);
    [box.stream updateConfiguration:box.config
                  completionHandler:^(NSError *error) {
                    if (error) {
                      rift_mac_share_log(1, "ScreenCaptureKit kept its rate: %s",
                                         error.localizedDescription.UTF8String ?: "no reason");
                    }
                  }];
  }
}

void rift_sck_stop(RiftSckStream *handle) {
  if (!handle) return;
  RiftSckStreamBox *box = CFBridgingRelease(handle);
  // Nothing reaches Rust from here on, whatever ScreenCaptureKit still sends.
  [box.output end];
  if (box.output.stoppedItself) {
    [box.stream removeStreamOutput:box.output type:SCStreamOutputTypeScreen error:nil];
    return;
  }
  BOOL timed_out = NO;
  NSError *failed = rift_sck_wait(
      ^(void (^done)(NSError *)) {
        [box.stream stopCaptureWithCompletionHandler:done];
      },
      &timed_out);
  if (failed || timed_out) {
    rift_mac_share_log(1, "ScreenCaptureKit's stop: %s",
                       timed_out ? "no answer" : (failed.localizedDescription.UTF8String ?: "?"));
  }
  [box.stream removeStreamOutput:box.output type:SCStreamOutputTypeScreen error:nil];
}
