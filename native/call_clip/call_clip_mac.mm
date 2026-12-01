// The clip tap's glue on the Mac: what the call plays, from flutter_webrtc's
// render pre-processing, into the ring (call_clip_core.cc), where
// call_clip.cc takes it from libwebrtc's on Linux and Windows. Built into the
// Rust library (rust/build.rs), and put on beside the noise filter
// (noise_filter_mac.mm).
#import <Foundation/Foundation.h>

#include <cstring>

#include "../noise_filter/audio_manager_mac.h"
#include "call_clip.h"

namespace {

// 10 ms at 48 kHz, the most libwebrtc's processing runs at.
constexpr size_t kMaxFrames = 480;

}  // namespace

// What the call plays, before it is played. It only reads: flutter_webrtc's
// module has its render pre-processing in place whether or not anything is
// added to it, as on the other desktops (CALLS.md, "How a call is played out
// on the desktop"). The rate follows from the block, 10 ms long, and the
// channels from the buffer, so a tap added after the module was set up needs
// no Initialize to start keeping.
@interface RiftCallClipTap : NSObject <RiftAudioProcessing>
@end

@implementation RiftCallClipTap {
  // Both channels side by side, for a buffer that does not keep them so.
  float _planar[2 * kMaxFrames];
  int _rate;
  int _channels;
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz
                                       channels:(size_t)channels {
  _rate = static_cast<int>(sampleRateHz);
  _channels = static_cast<int>(channels);
  rift::CallClipFormat(_rate, _channels);
}

- (void)audioProcessingProcess:(id<RiftAudioBuffer>)audioBuffer {
  const size_t frames = audioBuffer.frames;
  const size_t channels = audioBuffer.channels;
  if (frames == 0 || frames > kMaxFrames || channels == 0) return;
  const int rate = static_cast<int>(frames) * 100;
  if (rate != _rate || static_cast<int>(channels) != _channels) {
    _rate = rate;
    _channels = static_cast<int>(channels);
    rift::CallClipFormat(_rate, _channels);
  }
  const float* left = [audioBuffer rawBufferForChannel:0];
  if (channels < 2) {
    rift::CallClipPlayed(left, static_cast<int>(frames), rate, 1);
    return;
  }
  // libwebrtc keeps a block's channels one after the other, which the ring
  // reads them as; copied together where they are not.
  const float* right = [audioBuffer rawBufferForChannel:1];
  const float* planar = left;
  if (right != left + frames) {
    std::memcpy(_planar, left, frames * sizeof(float));
    std::memcpy(_planar + frames, right, frames * sizeof(float));
    planar = _planar;
  }
  rift::CallClipPlayed(planar, static_cast<int>(frames), rate, 2);
}

- (void)audioProcessingRelease {
}

@end

namespace rift {

namespace {

// Kept for the life of the process, as the adapter calls it until then.
RiftCallClipTap* g_mac_tap = nil;

}  // namespace

bool InstallCallClip() {
  if (CallClipIsInstalled()) return true;
  id<RiftAudioProcessingAdapter> adapter =
      RiftAudioManagerAdapter(@selector(renderPreProcessingAdapter));
  if (adapter == nil) return false;
  g_mac_tap = [[RiftCallClipTap alloc] init];
  [adapter addProcessing:g_mac_tap];
  CallClipInstalled();
  return true;
}

}  // namespace rift
