// The sound of a Mac share, for `macos.rs`: what Apple's share picker
// chose, heard as it is chosen, and an audio-only ScreenCaptureKit stream of
// that same choice.
//
// Every Mac capture is picked in the app's one shared picker
// (SCContentSharingPicker.sharedPicker), whether libwebrtc's capturer or
// Rift's own stream put it up, and the shared picker tells every observer
// what was picked. So this listens beside them, and hands Rust each new
// capture's filter; Rust keeps the newest. The sound is then a second stream
// on that filter: ScreenCaptureKit's audio is per application, so a
// display's filter carries every app's sound and a window's carries its
// app's, and `excludesCurrentProcessAudio` leaves Rift's own (the call, the
// cues) out, which would otherwise play everyone back to themselves.
//
// Objective-C rather than Rust bindings, so `scripts/macos/check_native.sh`
// checks it against the SDK on Linux. build.rs compiles it with ARC for
// macOS only.

#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

// ── What Rust reads ─────────────────────────────────────────────

#define RIFT_SOUND_MAX_BUFFERS 8

// How each sample is stored, as `macos.rs` reads the number.
enum {
  RiftSoundFloat32 = 0,
  RiftSoundInt16 = 1,
  RiftSoundInt32 = 2,
  RiftSoundUnreadable = 3,
};

// One block of sound as ScreenCaptureKit sent it: `macos.rs` declares the
// same struct, and both check its layout.
typedef struct {
  double rate;
  uint32_t channels;
  uint32_t frames;
  uint32_t format;
  uint32_t interleaved;
  uint32_t buffers;
  const void *data[RIFT_SOUND_MAX_BUFFERS];
  uint32_t bytes[RIFT_SOUND_MAX_BUFFERS];
} RiftSoundBlock;

_Static_assert(offsetof(RiftSoundBlock, data) == 32, "macos.rs reads data at 32");
_Static_assert(offsetof(RiftSoundBlock, bytes) == 96, "macos.rs reads bytes at 96");
_Static_assert(sizeof(RiftSoundBlock) == 128, "macos.rs takes 128 bytes");

// A new capture's pick: a retained SCContentFilter, Rust's to release.
typedef void (*RiftSoundPicked)(void *filter);
typedef void (*RiftSoundHeard)(void *ctx, const RiftSoundBlock *block);
typedef void (*RiftSoundStopped)(void *ctx, const char *why);

// How long a start or a stop waits for ScreenCaptureKit to answer: inside
// the 5 s a share gives its sound to open (`OPEN_WAIT`), so a start that
// takes too long fails here rather than opening after the share gave up.
static const int64_t RiftSoundWait = 4 * NSEC_PER_SEC;

// ── The picker ─────────────────────────────────────────────────

static RiftSoundPicked rift_sound_picked;

API_AVAILABLE(macos(14.0))
@interface RiftSoundPickListener : NSObject <SCContentSharingPickerObserver>
@end

@implementation RiftSoundPickListener

// A new capture's picker is presented for no stream yet; one for a stream
// already running is the menu bar's, asked to change what that stream shows,
// and is the stream owner's to follow.
- (void)contentSharingPicker:(SCContentSharingPicker *)picker
         didUpdateWithFilter:(SCContentFilter *)filter
                   forStream:(SCStream *)stream {
  if (stream == nil && filter != nil) {
    rift_sound_picked((void *)CFBridgingRetain(filter));
  }
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
          didCancelForStream:(SCStream *)stream {
}

- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
}

@end

// Held for the life of the app: the picker is the app's, and so is this.
static id rift_sound_listener;

// Starts hearing every pick for a new capture, once for the life of the
// app; later calls do nothing. 0 where there is no picker (before macOS 14,
// which Rift does not run on).
int32_t rift_share_sound_listen(RiftSoundPicked picked) {
  if (@available(macOS 14.0, *)) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      rift_sound_picked = picked;
      rift_sound_listener = [[RiftSoundPickListener alloc] init];
      [SCContentSharingPicker.sharedPicker addObserver:rift_sound_listener];
    });
    return 1;
  }
  return 0;
}

// Lets go of a filter handed to Rust.
void rift_share_sound_release(void *filter) {
  if (filter) CFRelease(filter);
}

// ── The stream ─────────────────────────────────────────────────

@interface RiftSoundOutput : NSObject <SCStreamOutput, SCStreamDelegate>
@end

@implementation RiftSoundOutput {
  RiftSoundHeard _heard;
  RiftSoundStopped _stopped;
  void *_ctx;
  // Cleared by a stop, under the lock every call into Rust holds, so none
  // comes after the stop returns.
  BOOL _alive;
}

- (instancetype)initWithHeard:(RiftSoundHeard)heard
                      stopped:(RiftSoundStopped)stopped
                          ctx:(void *)ctx {
  if ((self = [super init])) {
    _heard = heard;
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

static uint32_t rift_sound_format(const AudioStreamBasicDescription *asbd) {
  if (asbd->mFormatID != kAudioFormatLinearPCM) return RiftSoundUnreadable;
  if (asbd->mFormatFlags & kAudioFormatFlagIsBigEndian) return RiftSoundUnreadable;
  if (asbd->mFormatFlags & kAudioFormatFlagIsFloat) {
    return asbd->mBitsPerChannel == 32 ? RiftSoundFloat32 : RiftSoundUnreadable;
  }
  if (!(asbd->mFormatFlags & kAudioFormatFlagIsSignedInteger)) return RiftSoundUnreadable;
  if (asbd->mBitsPerChannel == 16) return RiftSoundInt16;
  if (asbd->mBitsPerChannel == 32) return RiftSoundInt32;
  return RiftSoundUnreadable;
}

- (void)stream:(SCStream *)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sample
                   ofType:(SCStreamOutputType)type {
  // The pictures are only there because ScreenCaptureKit makes them; the
  // stream is for its sound.
  if (type != SCStreamOutputTypeAudio || !CMSampleBufferIsValid(sample)) return;
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
  const AudioStreamBasicDescription *asbd =
      format ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
  if (!asbd) return;
  size_t needed = 0;
  if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, &needed, NULL, 0, NULL,
                                                              NULL, 0, NULL) != noErr ||
      needed == 0) {
    return;
  }
  AudioBufferList *list = malloc(needed);
  if (!list) return;
  CMBlockBufferRef held = NULL;
  OSStatus status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sample, NULL, list, needed, kCFAllocatorDefault, kCFAllocatorDefault,
      kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &held);
  if (status == noErr) {
    RiftSoundBlock block = {0};
    block.rate = asbd->mSampleRate;
    block.channels = asbd->mChannelsPerFrame;
    block.frames = (uint32_t)CMSampleBufferGetNumSamples(sample);
    block.format = rift_sound_format(asbd);
    block.interleaved = (asbd->mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? 0 : 1;
    block.buffers = list->mNumberBuffers < RIFT_SOUND_MAX_BUFFERS ? list->mNumberBuffers
                                                                  : RIFT_SOUND_MAX_BUFFERS;
    for (uint32_t i = 0; i < block.buffers; i++) {
      block.data[i] = list->mBuffers[i].mData;
      block.bytes[i] = list->mBuffers[i].mDataByteSize;
    }
    @synchronized(self) {
      if (_alive) _heard(_ctx, &block);
    }
  }
  if (held) CFRelease(held);
  free(list);
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
  const char *why = error.localizedDescription.UTF8String;
  @synchronized(self) {
    if (_alive) _stopped(_ctx, why ? why : "the stream stopped");
  }
}

@end

@interface RiftSoundStreamBox : NSObject
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) RiftSoundOutput *output;
@end

@implementation RiftSoundStreamBox
@end

// Waits for a completion handler's error, nil for none; says in `timed_out`
// whether it never came.
static NSError *rift_sound_wait(void (^start)(void (^)(NSError *)), BOOL *timed_out) {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block NSError *failed = nil;
  start(^(NSError *error) {
    failed = error;
    dispatch_semaphore_signal(done);
  });
  *timed_out =
      dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, RiftSoundWait)) != 0;
  return failed;
}

// Starts the sound of `filter` (one `rift_share_sound_listen` handed over),
// every app's but Rift's. Each block goes to `heard` and a stream that ends
// by itself to `stopped`, with `ctx`, on ScreenCaptureKit's queue, until
// `rift_share_sound_stop`. NULL, with the reason in `error`, if it did not
// start.
void *rift_share_sound_start(void *filter_ref, RiftSoundHeard heard, RiftSoundStopped stopped,
                             void *ctx, char *error, size_t error_len) {
  if (@available(macOS 14.0, *)) {
    SCContentFilter *filter = (__bridge SCContentFilter *)filter_ref;
    SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
    config.capturesAudio = YES;
    config.excludesCurrentProcessAudio = YES;
    // What the share's track takes; each block still says what it is.
    config.sampleRate = 48000;
    config.channelCount = 2;
    // The pictures nobody looks at: as small and as rare as can be.
    config.width = 2;
    config.height = 2;
    config.minimumFrameInterval = CMTimeMake(1, 1);
    config.showsCursor = NO;

    RiftSoundOutput *output = [[RiftSoundOutput alloc] initWithHeard:heard
                                                             stopped:stopped
                                                                 ctx:ctx];
    SCStream *stream = [[SCStream alloc] initWithFilter:filter
                                          configuration:config
                                               delegate:output];
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_queue_t queue = dispatch_queue_create("app.rift.share-sound", attr);
    NSError *failed = nil;
    // A picture output too, which drops what it is given: without one
    // ScreenCaptureKit says in the log for every picture that it has
    // nowhere to send it.
    if (![stream addStreamOutput:output
                            type:SCStreamOutputTypeAudio
              sampleHandlerQueue:queue
                           error:&failed] ||
        ![stream addStreamOutput:output
                            type:SCStreamOutputTypeScreen
              sampleHandlerQueue:queue
                           error:&failed]) {
      snprintf(error, error_len, "ScreenCaptureKit took no output: %s",
               failed.localizedDescription.UTF8String ?: "no reason given");
      return NULL;
    }
    BOOL timed_out = NO;
    // A start that answers after Rift gave up on it is stopped there: it
    // would capture, with a second sharing entry in the menu bar, for a share
    // Rift shows as silent. The handler holds the stream till then.
    __block BOOL gave_up = NO;
    failed = rift_sound_wait(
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
               timed_out ? "no answer"
                         : (failed.localizedDescription.UTF8String ?: "no reason given"));
      return NULL;
    }
    RiftSoundStreamBox *box = [[RiftSoundStreamBox alloc] init];
    box.stream = stream;
    box.output = output;
    return (void *)CFBridgingRetain(box);
  }
  snprintf(error, error_len, "a share's sound needs macOS 14");
  return NULL;
}

// Stops a stream `rift_share_sound_start` started. Once it returns, nothing
// reaches the callbacks it was given.
void rift_share_sound_stop(void *handle) {
  if (!handle) return;
  RiftSoundStreamBox *box = CFBridgingRelease(handle);
  [box.output end];
  BOOL timed_out = NO;
  rift_sound_wait(
      ^(void (^done)(NSError *)) {
        [box.stream stopCaptureWithCompletionHandler:done];
      },
      &timed_out);
}
