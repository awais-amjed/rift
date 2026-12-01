#include <atomic>
#include <chrono>

#include "call_clip.h"
#include "clip_store.h"

namespace rift {

namespace {

// Never destroyed, like the tap: libwebrtc's audio threads may still hand
// over a block while the process exits, after static destructors have run.
ClipStore& g_store = *new ClipStore();
std::atomic<bool> g_installed{false};
std::atomic<int32_t> g_render_rate{0};
std::atomic<int32_t> g_render_channels{0};

int64_t NowUs() {
  return std::chrono::duration_cast<std::chrono::microseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

}  // namespace

void CallClipMic(const float* mono, int frames, int rate) {
  g_store.WriteMic(mono, frames, rate, NowUs());
}

void CallClipPlayed(const float* planar, int frames, int rate, int channels) {
  g_store.WriteCall(planar, frames, rate, channels, NowUs());
}

void CallClipFormat(int rate, int channels) {
  g_render_rate.store(rate, std::memory_order_relaxed);
  g_render_channels.store(channels, std::memory_order_relaxed);
}

void CallClipInstalled() { g_installed.store(true); }

bool CallClipIsInstalled() { return g_installed.load(); }

}  // namespace rift

int32_t rift_call_clip_available(void) {
  return rift::g_installed.load() ? 1 : 0;
}

void rift_call_clip_configure(int32_t seconds, int32_t include_mic) {
  // The longest clip is two minutes (AppCubit.clipLengths). A length read
  // back from a damaged saved state is held to that, rather than allocating
  // what it says and ending the process at every join when that fails.
  constexpr int32_t kLongestSeconds = 120;
  if (seconds > kLongestSeconds) seconds = kLongestSeconds;
  rift::g_store.Configure(seconds, include_mic != 0);
}

void rift_call_clip_set_writing(int32_t on) {
  rift::g_store.SetWriting(on != 0, rift::NowUs());
}

int64_t rift_call_clip_frames(void) {
  // Dart asks this just before taking a clip: the quiet since the last
  // block is the end of it.
  rift::g_store.CatchUp(rift::NowUs());
  return rift::g_store.Frames();
}

int64_t rift_call_clip_snapshot(int16_t* out, int64_t max_frames) {
  if (out == nullptr || max_frames <= 0) return 0;
  return rift::g_store.Snapshot(out, max_frames);
}

int32_t rift_call_clip_stats(int64_t* out, int32_t count) {
  if (out == nullptr || count < rift::ClipStore::kStatsCount) return 0;
  rift::g_store.Stats(out);
  return rift::ClipStore::kStatsCount;
}

void rift_call_clip_format(int32_t* rate, int32_t* channels) {
  if (rate != nullptr) *rate = rift::g_render_rate.load();
  if (channels != nullptr) *channels = rift::g_render_channels.load();
}
