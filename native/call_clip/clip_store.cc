#include "clip_store.h"

#include <algorithm>
#include <cmath>
#include <numeric>

namespace rift {

namespace {

// Longest block libwebrtc hands over: 10 ms at 48 kHz, with room to spare.
constexpr int kMaxBlockOut = 4800;

// A lane silent this much longer than a block went quiet (the mic muted, the
// call's playout stopped); the gap is kept as silence so what came before
// stays where it was said.
constexpr int64_t kGapUs = 50000;

// The rates libwebrtc's processing runs at besides kRate.
constexpr int kConverterRates[] = {8000, 16000, 32000};

int16_t ToS16(float v) {
  const float r = std::nearbyint(v);
  if (r > 32767.0f) return 32767;
  if (r < -32768.0f) return -32768;
  return static_cast<int16_t>(r);
}

int16_t Saturate(int32_t v) {
  if (v > 32767) return 32767;
  if (v < -32768) return -32768;
  return static_cast<int16_t>(v);
}

}  // namespace

void ClipStore::Converter::Build() {
  for (int i = 0; i < 3; ++i) {
    if (filters[i]) continue;
    const int g = std::gcd(kRate, kConverterRates[i]);
    filters[i] =
        std::make_unique<RateConverter>(kRate / g, kConverterRates[i] / g);
  }
}

bool ClipStore::Converter::Ensure(int new_rate) {
  if (new_rate == rate) return rate == kRate || filter != nullptr;
  rate = new_rate;
  filter = nullptr;
  if (new_rate == kRate) return true;
  for (int i = 0; i < 3; ++i) {
    if (kConverterRates[i] != new_rate) continue;
    if (!filters[i]) return false;
    // Fresh, as one built for the change would be.
    filters[i]->Reset();
    filter = filters[i].get();
    return true;
  }
  return false;
}

void ClipStore::Converter::Run(const float* in, int frames, float* out) {
  if (filter == nullptr) {
    std::copy(in, in + frames, out);
    return;
  }
  filter->Process(in, frames, out);
}

void ClipStore::Configure(int seconds, bool include_mic) {
  std::lock_guard<std::mutex> call_lock(call_.lock);
  std::lock_guard<std::mutex> mic_lock(mic_.lock);
  if (seconds <= 0) {
    call_.ring.reset();
    mic_.ring.reset();
    call_.end_us = mic_.end_us = -1;
    call_.clock_us = mic_.clock_us = -1;
    call_.stats = mic_.stats = LaneStats{};
    return;
  }
  const int64_t capacity = static_cast<int64_t>(seconds) * kRate;
  if (!call_.ring) call_.stats = LaneStats{};
  call_.ring = call_.ring ? call_.ring->Resized(capacity) : ClipRing(capacity, 2);
  if (include_mic) {
    if (!mic_.ring) mic_.stats = LaneStats{};
    mic_.ring = mic_.ring ? mic_.ring->Resized(capacity) : ClipRing(capacity, 1);
  } else {
    mic_.ring.reset();
    mic_.end_us = mic_.clock_us = -1;
  }
  for (Lane* lane : {&call_, &mic_}) {
    for (Converter& converter : lane->convert) converter.Build();
    lane->left.reserve(kMaxBlockOut);
    lane->right.reserve(kMaxBlockOut);
    lane->frames.reserve(kMaxBlockOut * 2);
  }
}

void ClipStore::SetWriting(bool on, int64_t now_us) {
  if (on) {
    if (writing_.load(std::memory_order_acquire)) return;
    // Counted before writing is seen on, so a block after it skips it.
    const int64_t stopped = stopped_us_.load(std::memory_order_acquire);
    if (stopped >= 0) {
      paused_us_.fetch_add(now_us - stopped, std::memory_order_acq_rel);
    }
    writing_.store(true, std::memory_order_release);
  } else if (writing_.exchange(false, std::memory_order_acq_rel)) {
    stopped_us_.store(now_us, std::memory_order_release);
  }
}

void ClipStore::Keep(Lane& lane, int converted, bool stereo, int block_frames,
                     int rate, int64_t now_us) {
  const int64_t block_us = static_cast<int64_t>(block_frames) * 1000000 / rate;
  const int64_t paused = paused_us_.load(std::memory_order_acquire);
  const int64_t skipped = paused - lane.paused_seen;
  if (lane.clock_us < 0) {
    lane.clock_us = now_us;
  } else {
    // The quiet since the frames kept ran out is kept, any pauses within it
    // (one or several rejoins) skipped.
    const int64_t gap_us = now_us - lane.clock_us - block_us - skipped;
    if (gap_us > kGapUs) {
      lane.ring->WriteSilence(gap_us * kRate / 1000000);
      lane.stats.quiet += gap_us * kRate / 1000000;
      lane.stats.gaps++;
      lane.stats.longest_gap_us = (std::max)(lane.stats.longest_gap_us, gap_us);
      lane.clock_us = now_us;
    } else {
      // Ahead of the wall clock after a burst, until a quiet uses it up;
      // never behind it, which a slow device would leave it.
      lane.clock_us =
          (std::max)(lane.clock_us + skipped + block_us, now_us);
    }
  }
  lane.stats.blocks++;
  lane.stats.kept += converted;
  if (lane.stats.rate != rate) {
    if (lane.stats.rate != 0) lane.stats.rate_changes++;
    lane.stats.rate = rate;
  }
  lane.paused_seen = paused;
  const int channels = lane.ring->Channels();
  lane.end_us = now_us;
  lane.frames.resize(static_cast<size_t>(converted * channels));
  for (int i = 0; i < converted; ++i) {
    if (channels == 2) {
      lane.frames[i * 2] = ToS16(lane.left[i]);
      lane.frames[i * 2 + 1] = ToS16(stereo ? lane.right[i] : lane.left[i]);
    } else {
      lane.frames[i] = ToS16(lane.left[i]);
    }
  }
  lane.ring->Write(lane.frames.data(), converted);
}

void ClipStore::WriteCall(const float* planar, int frames, int rate,
                          int channels, int64_t now_us) {
  if (!writing_.load(std::memory_order_acquire) || frames <= 0 || rate <= 0) {
    return;
  }
  std::unique_lock<std::mutex> lock(call_.lock, std::try_to_lock);
  if (!lock.owns_lock() || !call_.ring) return;
  const int converted = static_cast<int>(
      static_cast<int64_t>(frames) * kRate / rate);
  if (converted > kMaxBlockOut) return;
  const bool stereo = channels >= 2;
  if (!call_.convert[0].Ensure(rate)) return;
  if (stereo && !call_.convert[1].Ensure(rate)) return;
  call_.left.resize(converted);
  call_.convert[0].Run(planar, frames, call_.left.data());
  if (stereo) {
    call_.right.resize(converted);
    call_.convert[1].Run(planar + frames, frames, call_.right.data());
  }
  Keep(call_, converted, stereo, frames, rate, now_us);
}

void ClipStore::WriteMic(const float* mono, int frames, int rate,
                         int64_t now_us) {
  if (!writing_.load(std::memory_order_acquire) || frames <= 0 || rate <= 0) {
    return;
  }
  std::unique_lock<std::mutex> lock(mic_.lock, std::try_to_lock);
  if (!lock.owns_lock() || !mic_.ring) return;
  const int converted = static_cast<int>(
      static_cast<int64_t>(frames) * kRate / rate);
  if (converted > kMaxBlockOut) return;
  if (!mic_.convert[0].Ensure(rate)) return;
  mic_.left.resize(converted);
  mic_.convert[0].Run(mono, frames, mic_.left.data());
  Keep(mic_, converted, false, frames, rate, now_us);
}

void ClipStore::CatchUp(int64_t now_us) {
  std::lock_guard<std::mutex> lock(call_.lock);
  if (!call_.ring || call_.clock_us < 0) return;
  // Both changed only from Dart's thread, which this runs on too.
  const bool writing = writing_.load(std::memory_order_acquire);
  const int64_t paused = paused_us_.load(std::memory_order_acquire);
  // While paused, the call is quiet only until the pause began; the pause
  // under way is counted by the first block after it, as usual.
  const int64_t until =
      writing ? now_us
              : (std::max)(stopped_us_.load(std::memory_order_acquire),
                           call_.clock_us);
  // From where the frames kept reach, which a burst may have put past the
  // last block's arrival.
  const int64_t gap_us = until - call_.clock_us - (paused - call_.paused_seen);
  if (gap_us <= kGapUs) return;
  call_.ring->WriteSilence(gap_us * kRate / 1000000);
  call_.stats.quiet += gap_us * kRate / 1000000;
  call_.stats.gaps++;
  call_.stats.longest_gap_us = (std::max)(call_.stats.longest_gap_us, gap_us);
  call_.end_us = call_.clock_us = until;
  call_.paused_seen = paused;
}

void ClipStore::Stats(int64_t* out) {
  std::lock_guard<std::mutex> call_lock(call_.lock);
  std::lock_guard<std::mutex> mic_lock(mic_.lock);
  int i = 0;
  for (Lane* lane : {&call_, &mic_}) {
    const LaneStats& s = lane->stats;
    for (int64_t v : {s.blocks, s.kept, s.quiet, s.gaps, s.longest_gap_us,
                      s.rate, s.rate_changes}) {
      out[i++] = v;
    }
  }
  out[i++] = last_offset_;
  out[i++] = last_mic_;
}

int64_t ClipStore::Frames() {
  std::lock_guard<std::mutex> lock(call_.lock);
  return call_.ring ? call_.ring->Size() : 0;
}

int64_t ClipStore::Snapshot(int16_t* out, int64_t max_frames) {
  last_offset_ = last_mic_ = 0;
  if (max_frames <= 0) return 0;
  // Each lane is locked only for its own copy, and nothing slow happens under
  // either lock: an audio thread that finds one taken drops its block, and
  // held through the whole copy and mix (tens of milliseconds at two
  // minutes) the next clip lost the audio played meanwhile. Dart's buffer is
  // fresh from calloc, so its pages are touched here first, not under the
  // call's lock.
  std::fill(out, out + max_frames * 2, int16_t{0});
  int64_t n = 0, call_end_us = -1, call_paused = 0;
  {
    std::lock_guard<std::mutex> lock(call_.lock);
    if (!call_.ring) return 0;
    n = call_.ring->CopyNewest(out, max_frames);
    call_end_us = call_.end_us;
    call_paused = call_.paused_seen;
  }
  // Configured only from this thread, so it cannot go between the locks.
  if (!mic_.ring || n == 0) return n;

  std::vector<int16_t> mic(static_cast<size_t>(n));
  int64_t m = 0, mic_end_us = -1, mic_paused = 0;
  {
    std::lock_guard<std::mutex> lock(mic_.lock);
    m = mic_.ring->CopyNewest(mic.data(), n);
    mic_end_us = mic_.end_us;
    mic_paused = mic_.paused_seen;
  }
  // The mic's newest frame sits where it was recorded: as far before the
  // call's newest as it stopped before the call did, less the pauses
  // between them, which the call's ring skipped. Each lane's end is the one
  // its copy was taken at.
  int64_t offset = 0;
  if (call_end_us >= 0 && mic_end_us >= 0) {
    const int64_t between = call_end_us - mic_end_us - (call_paused - mic_paused);
    if (between > 0) offset = between * kRate / 1000000;
  }
  const int64_t start = n - offset - m;
  int64_t mixed = 0;
  for (int64_t i = 0; i < m; ++i) {
    const int64_t at = start + i;
    if (at < 0 || at >= n) continue;
    out[at * 2] = Saturate(int32_t{out[at * 2]} + mic[i]);
    out[at * 2 + 1] = Saturate(int32_t{out[at * 2 + 1]} + mic[i]);
    mixed++;
  }
  last_offset_ = offset;
  last_mic_ = mixed;
  return n;
}

}  // namespace rift
