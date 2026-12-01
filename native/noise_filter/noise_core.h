#ifndef RIFT_NOISE_FILTER_NOISE_CORE_H_
#define RIFT_NOISE_FILTER_NOISE_CORE_H_

namespace rift {

// What the noise filter does to the microphone — the model, the mic volume
// and push-to-talk's silence — apart from how the blocks reach it. Each
// platform's glue hands it libwebrtc's capture blocks: libwebrtc's own
// CustomProcessing on Linux and Windows (noise_filter.cc), flutter_webrtc's
// AudioManager on the Mac (noise_filter_mac.mm). Everything Dart sets goes
// through the rift_noise_filter_* functions (noise_filter.h), which reach
// the one core the glue put on.
class NoiseCore;

// Makes the core and makes it the one the rift_noise_filter_* functions
// reach, once: a second call returns the first core. Never freed, as
// libwebrtc's threads may hand over a block until the process ends. Called
// by the glue once it knows it can put the core on the microphone.
NoiseCore* InstallNoiseCore();

// Whether InstallNoiseCore has run.
bool NoiseCoreInstalled();

// libwebrtc (re)started its processing: the model and the limiter start
// afresh on the next block.
void NoiseCoreRestart(NoiseCore* core);

// One 10 ms block of the microphone's first channel, in libwebrtc's S16
// float range, filtered in place. Called on libwebrtc's capture thread, which
// it never blocks or allocates on.
void NoiseCoreProcess(NoiseCore* core, int num_frames, float* buffer);

}  // namespace rift

#endif  // RIFT_NOISE_FILTER_NOISE_CORE_H_
