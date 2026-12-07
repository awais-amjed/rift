#include "call_clip.h"

#include <flutter_webrtc.h>
#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>

namespace rift {

namespace {

// What the call plays, before libwebrtc plays it. It only reads.
//
// flutter_webrtc's libwebrtc installs an empty render pre-processor of its
// own and plays its copy of the audio whether or not one is set (CALLS.md,
// "How a call is played out on the desktop"), so putting this one there
// changes nothing about what is heard. `buffer` is the first channel of
// libwebrtc's full-band buffer, in its S16 float range; a second channel
// follows it in the same block, num_frames later. Read only when Initialize
// said there are two (verified with a left-only tone, TESTING.md).
class RenderTap final : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  void Initialize(int sample_rate_hz, int num_channels) override {
    rate_ = sample_rate_hz;
    channels_ = num_channels;
    CallClipFormat(rate_, channels_);
  }

  void Reset(int new_rate) override {
    rate_ = new_rate;
    CallClipFormat(rate_, channels_);
  }

  void Process(int, int num_frames, int, float* buffer) override {
    if (rate_ <= 0 || num_frames * 100 != rate_) return;
    CallClipPlayed(buffer, num_frames, rate_, channels_ >= 2 ? 2 : 1);
  }

  void Release() override {}

  // Kept for the life of the process, as libwebrtc holds a raw pointer.
  ~RenderTap() override = default;

 private:
  int rate_ = 0;
  int channels_ = 1;
};

flutter_webrtc_plugin::FlutterWebRTC* SharedWebRTC() {
#if defined(_WIN32)
  return FlutterWebRTCPluginSharedInstance();
#else
  return flutter_webrtc_plugin_get_shared_instance();
#endif
}

}  // namespace

bool InstallCallClip() {
  if (CallClipIsInstalled()) return true;
  flutter_webrtc_plugin::FlutterWebRTC* webrtc = SharedWebRTC();
  if (webrtc == nullptr) return false;
  libwebrtc::scoped_refptr<libwebrtc::RTCAudioProcessing> processing =
      webrtc->audio_processing();
  if (processing.get() == nullptr) return false;
  // Never freed: libwebrtc calls it from the playout thread until the
  // process ends.
  processing->SetRenderPreProcessing(new RenderTap());
  CallClipInstalled();
  return true;
}

}  // namespace rift
