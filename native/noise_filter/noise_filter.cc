#include "noise_filter.h"

#include <flutter_webrtc.h>
#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>

#include "noise_core.h"

namespace rift {

namespace {

// Hands libwebrtc's capture blocks to the core (noise_core.h). Called by
// libwebrtc on its capture thread, under a lock it holds for Initialize,
// Reset and Process alike.
class NoiseProcessing final
    : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  explicit NoiseProcessing(NoiseCore* core) : core_(core) {}

  // Kept for the life of the process, as libwebrtc holds a raw pointer.
  ~NoiseProcessing() override = default;

  void Initialize(int, int) override { NoiseCoreRestart(core_); }

  void Reset(int) override { NoiseCoreRestart(core_); }

  void Release() override {}

  void Process(int, int num_frames, int, float* buffer) override {
    NoiseCoreProcess(core_, num_frames, buffer);
  }

 private:
  NoiseCore* const core_;
};

flutter_webrtc_plugin::FlutterWebRTC* SharedWebRTC() {
#if defined(_WIN32)
  return FlutterWebRTCPluginSharedInstance();
#else
  return flutter_webrtc_plugin_get_shared_instance();
#endif
}

}  // namespace

bool InstallNoiseFilter() {
  if (NoiseCoreInstalled()) return true;
  flutter_webrtc_plugin::FlutterWebRTC* webrtc = SharedWebRTC();
  if (webrtc == nullptr) return false;
  libwebrtc::scoped_refptr<libwebrtc::RTCAudioProcessing> processing =
      webrtc->audio_processing();
  if (processing.get() == nullptr) return false;

  // Never freed: libwebrtc keeps the pointer for as long as the factory lives,
  // and calls it from the capture thread until the process ends.
  processing->SetCapturePostProcessing(
      new NoiseProcessing(InstallNoiseCore()));
  return true;
}

}  // namespace rift
