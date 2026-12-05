// A chat video or sound played by AVFoundation (av_clip.h): an AVPlayer on
// an asset read through RiftAvLoader, its pictures taken from a video output
// as they fall due, by Rust's clip thread, which makes every call here.
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>

#include <stdatomic.h>
#include <string.h>

#import "av_loader.h"

// Whether |error| says the file cannot be read or decoded here, rather than
// that something went wrong while it was.
static int32_t KindOf(NSError *error) {
  if ([error.domain isEqualToString:AVFoundationErrorDomain]) {
    switch (error.code) {
      case AVErrorFileFormatNotRecognized:
      case AVErrorFileFailedToParse:
      case AVErrorFailedToParse:
      case AVErrorDecoderNotFound:
      case AVErrorFormatUnsupported:
        return kRiftAvCannotDecode;
      default:
        break;
    }
  }
  return kRiftAvFailed;
}

// |error| in words, then, after " [", its domain and code and those of the
// error under it: AVFoundation's catch-all says only "The operation could
// not be completed", and the cause is underneath.
static NSString *Described(NSError *error) {
  NSString *words = error.localizedDescription ?: @"It failed";
  NSError *under = error.userInfo[NSUnderlyingErrorKey];
  if (under == nil) {
    return [NSString stringWithFormat:@"%@ [%@ %ld]", words, error.domain,
                                      (long)error.code];
  }
  return [NSString stringWithFormat:@"%@ [%@ %ld; under it %@ %ld]", words,
                                    error.domain, (long)error.code,
                                    under.domain, (long)under.code];
}

static double Seconds(CMTime time) {
  if (!CMTIME_IS_NUMERIC(time)) return -1;
  const double seconds = CMTimeGetSeconds(time);
  return isfinite(seconds) && seconds >= 0 ? seconds : -1;
}

@interface RiftAvPlayer : NSObject
@end

@implementation RiftAvPlayer {
 @public
  RiftAvLoader *_loader;
  AVURLAsset *_asset;
  AVPlayerItem *_item;
  AVPlayerItemVideoOutput *_output;
  AVPlayer *_player;
  NSArray<id> *_observers;
  atomic_bool _ended;
  // Seeks asked for whose handlers have not run.
  atomic_int _seeks;
  // Its failure while playing (a read that failed, a decode), once.
  NSError *_failure;
  NSLock *_failureLock;
  // Whether the first picture has been asked for.
  BOOL _primed;
}

- (void)failedWith:(NSError *)error {
  [_failureLock lock];
  if (_failure == nil) _failure = error;
  [_failureLock unlock];
}

- (NSError *)failure {
  [_failureLock lock];
  NSError *failure = _failure;
  [_failureLock unlock];
  return failure;
}

@end

RiftAvClip *rift_av_clip_open(RiftAvFile file, const char *output, char *why,
                              size_t why_size) {
  @autoreleasepool {
    RiftAvLoader *loader = [[RiftAvLoader alloc] initWithFile:file];
    if (loader == nil) {
      RiftAvSay(why, why_size, @"No loader for the file");
      return NULL;
    }
    RiftAvPlayer *clip = [[RiftAvPlayer alloc] init];
    clip->_failureLock = [[NSLock alloc] init];
    atomic_init(&clip->_ended, false);
    atomic_init(&clip->_seeks, 0);
    clip->_loader = loader;
    clip->_asset = [loader asset];
    clip->_item = [AVPlayerItem playerItemWithAsset:clip->_asset];
    // BGRA: AVFoundation turns the file's colour into RGB on the GPU by the
    // matrix the file says, which Flutter's NV12 path, BT.601 only, would not.
    NSDictionary *pictures = @{
      (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
      (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
      (id)kCVPixelBufferMetalCompatibilityKey : @YES,
    };
    clip->_output =
        [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:pictures];
    [clip->_item addOutput:clip->_output];
    clip->_player = [AVPlayer playerWithPlayerItem:clip->_item];
    clip->_player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    if (output != NULL && output[0] != '\0' && strcmp(output, "default") != 0) {
      clip->_player.audioOutputDeviceUniqueID = @(output);
    }

    __weak RiftAvPlayer *weak = clip;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    clip->_observers = @[
      [center addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                          object:clip->_item
                           queue:nil
                      usingBlock:^(NSNotification *note) {
                        RiftAvPlayer *strong = weak;
                        if (strong != nil) atomic_store(&strong->_ended, true);
                      }],
      [center addObserverForName:AVPlayerItemFailedToPlayToEndTimeNotification
                          object:clip->_item
                           queue:nil
                      usingBlock:^(NSNotification *note) {
                        NSError *error =
                            note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
                        [weak failedWith:error ?: [NSError errorWithDomain:AVFoundationErrorDomain
                                                                      code:AVErrorUnknown
                                                                  userInfo:nil]];
                      }],
    ];

    // A video output gives the picture as the file stores it; a phone's
    // video stored on its side is turned by its track's transform, which a
    // video composition made from the asset applies.
    AVURLAsset *asset = clip->_asset;
    __weak AVPlayerItem *item = clip->_item;
    [asset loadTracksWithMediaType:AVMediaTypeVideo
                 completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
                   if (tracks.count == 0) return;
                   [AVVideoComposition
                       videoCompositionWithPropertiesOfAsset:asset
                                           completionHandler:^(
                                               AVVideoComposition *composition,
                                               NSError *failed) {
                                             if (composition != nil) {
                                               item.videoComposition = composition;
                                             }
                                           }];
                 }];
    return (__bridge_retained RiftAvClip *)clip;
  }
}

static RiftAvPlayer *Player(RiftAvClip *clip) {
  return (__bridge RiftAvPlayer *)clip;
}

void rift_av_clip_play(RiftAvClip *clip) {
  @autoreleasepool {
    [Player(clip)->_player play];
  }
}

void rift_av_clip_pause(RiftAvClip *clip) {
  @autoreleasepool {
    [Player(clip)->_player pause];
  }
}

void rift_av_clip_seek(RiftAvClip *clip, uint64_t position_ms) {
  @autoreleasepool {
    // Exact, so the picture shown and the time said are where it was asked.
    // The handler runs once for every seek, a cancelled one too.
    RiftAvPlayer *p = Player(clip);
    atomic_fetch_add(&p->_seeks, 1);
    __weak RiftAvPlayer *weak = p;
    [p->_player seekToTime:CMTimeMake((int64_t)position_ms, 1000)
           toleranceBefore:kCMTimeZero
            toleranceAfter:kCMTimeZero
         completionHandler:^(BOOL finished) {
           RiftAvPlayer *strong = weak;
           if (strong != nil) atomic_fetch_sub(&strong->_seeks, 1);
         }];
  }
}

void rift_av_clip_set_volume(RiftAvClip *clip, float volume) {
  @autoreleasepool {
    // AVPlayer stops at 1: louder than recorded is not on offer here, as on
    // Windows.
    Player(clip)->_player.volume = volume < 0 ? 0 : volume > 1 ? 1 : volume;
  }
}

void rift_av_clip_state(RiftAvClip *clip, RiftAvState *state, char *why,
                        size_t why_size) {
  @autoreleasepool {
    RiftAvPlayer *p = Player(clip);
    AVPlayerItem *item = p->_item;
    memset(state, 0, sizeof *state);
    state->ended = atomic_exchange(&p->_ended, false) ? 1 : 0;
    NSError *failure = nil;
    if (item.status == AVPlayerItemStatusFailed) {
      failure = item.error;
    } else if (p->_player.status == AVPlayerStatusFailed) {
      failure = p->_player.error;
    } else {
      failure = [p failure];
    }
    if (failure != nil) {
      state->failed = KindOf(failure);
      RiftAvSay(why, why_size, Described(failure));
    } else if (item.status == AVPlayerItemStatusReadyToPlay) {
      state->ready = 1;
      if (!p->_primed) {
        // A paused player decodes nothing until it is moved: moved to where
        // it is, the video output gets the first picture to show.
        p->_primed = YES;
        [p->_player seekToTime:kCMTimeZero
               toleranceBefore:kCMTimeZero
                toleranceAfter:kCMTimeZero
             completionHandler:^(BOOL finished){
             }];
      }
    }
    state->seeking = atomic_load(&p->_seeks) > 0 ? 1 : 0;
    state->position = Seconds(item.currentTime);
    state->duration = Seconds(item.duration);
  }
}

void *rift_av_clip_picture(RiftAvClip *clip) {
  @autoreleasepool {
    AVPlayerItemVideoOutput *output = Player(clip)->_output;
    const CMTime now = [output itemTimeForHostTime:CACurrentMediaTime()];
    if (![output hasNewPixelBufferForItemTime:now]) return NULL;
    return [output copyPixelBufferForItemTime:now itemTimeForDisplay:NULL];
  }
}

void rift_av_clip_close(RiftAvClip *clip) {
  @autoreleasepool {
    RiftAvPlayer *p = (__bridge_transfer RiftAvPlayer *)clip;
    for (id observer in p->_observers) {
      [NSNotificationCenter.defaultCenter removeObserver:observer];
    }
    [p->_loader stop];
    [p->_player pause];
    [p->_item removeOutput:p->_output];
    [p->_player replaceCurrentItemWithPlayerItem:nil];
    [p->_asset cancelLoading];
  }
}
