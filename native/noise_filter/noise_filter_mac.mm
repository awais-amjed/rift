// The noise filter's glue on the Mac: the core (noise_core.h) on
// flutter_webrtc's capture post-processing, where noise_filter.cc puts it on
// libwebrtc's on Linux and Windows. Built into the Rust library
// (rust/build.rs); the runner puts it on (rift_audio_processing_install).
#import <Foundation/Foundation.h>

#include <algorithm>

#include "../call_clip/call_clip.h"
#include "audio_manager_mac.h"
#include "noise_core.h"
#include "noise_filter.h"

// Hands each 10 ms of the microphone, after WebRTC's own processing, to the
// core. Its first channel, as on Linux and Windows: the capture is mono by
// then. Should it ever have more, the others are made copies of the first,
// so push-to-talk's silence and the mic volume reach them too.
@interface RiftNoiseProcessing : NSObject <RiftAudioProcessing>
- (instancetype)initWithCore:(rift::NoiseCore*)core;
@end

@implementation RiftNoiseProcessing {
  rift::NoiseCore* _core;
}

- (instancetype)initWithCore:(rift::NoiseCore*)core {
  if (self = [super init]) _core = core;
  return self;
}

- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz
                                       channels:(size_t)channels {
  rift::NoiseCoreRestart(_core);
}

- (void)audioProcessingProcess:(id<RiftAudioBuffer>)audioBuffer {
  const size_t frames = audioBuffer.frames;
  if (frames == 0 || audioBuffer.channels == 0) return;
  float* first = [audioBuffer rawBufferForChannel:0];
  rift::NoiseCoreProcess(_core, static_cast<int>(frames), first);
  for (size_t channel = 1; channel < audioBuffer.channels; channel++) {
    float* other = [audioBuffer rawBufferForChannel:channel];
    if (other != nullptr && other != first) {
      std::copy(first, first + frames, other);
    }
  }
}

- (void)audioProcessingRelease {
}

@end

namespace rift {

namespace {

// Kept for the life of the process, as the adapter calls it until then.
RiftNoiseProcessing* g_mac_processing = nil;

}  // namespace

bool InstallNoiseFilter() {
  if (NoiseCoreInstalled()) return true;
  id<RiftAudioProcessingAdapter> adapter =
      RiftAudioManagerAdapter(@selector(capturePostProcessingAdapter));
  if (adapter == nil) return false;
  g_mac_processing =
      [[RiftNoiseProcessing alloc] initWithCore:InstallNoiseCore()];
  [adapter addProcessing:g_mac_processing];
  return true;
}

}  // namespace rift

// Called once by the runner, after the plugins are registered
// (macos/Runner/Native/RiftNative.m), as the Linux and Windows runners call
// InstallNoiseFilter and InstallCallClip.
extern "C" __attribute__((visibility("default"))) void
rift_audio_processing_install(void) {
  rift::InstallNoiseFilter();
  rift::InstallCallClip();
}
