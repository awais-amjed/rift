#ifndef RIFT_CALL_CLIP_CLIP_STORE_H_
#define RIFT_CALL_CLIP_CLIP_STORE_H_

#include <stdint.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <vector>

#include "../noise_filter/rate_converter.h"
#include "clip_ring.h"

namespace rift {

// The last stretch of a call, kept for clips (CALLS.md, "Clipping a call"):
// what the call played, 48 kHz stereo, and on request the microphone beside
// it, mixed in when a clip is taken.
//
// Written from libwebrtc's audio threads (render for the call, capture for
// the mic), configured and read from Dart's. An audio thread never waits: it
// only try-locks, and a block that finds the lock taken is dropped, which
// costs a clip 10 ms rather than costing the call a glitch. So Dart's side
// holds a lane's lock only for a copy of it (Snapshot).
class ClipStore {
 public:
  static constexpr int kRate = 48000;

  // seconds 0 frees everything. A shorter length keeps the newest audio.
  void Configure(int seconds, bool include_mic);

  // Whether blocks are kept. Off while Rift rejoins a call; on again once
  // the call has been told (the `clipping` attribute). The pause is not
  // filled with silence: the clip simply jumps over it. A quiet stretch on
  // either side of it, when libwebrtc handed over no blocks, is still the
  // call, and is kept as silence; `now_us` marks where the pause began and
  // ended.
  void SetWriting(bool on, int64_t now_us);

  // A 10 ms block of what the call plays, channel-planar (channels 1 or 2,
  // the right after the left, as libwebrtc lays them out), in its S16 float
  // range, at `rate`.
  void WriteCall(const float* planar, int frames, int rate, int channels,
                 int64_t now_us);

  // A 10 ms block of the microphone as the call hears it.
  void WriteMic(const float* mono, int frames, int rate, int64_t now_us);

  // Keeps the quiet since the call's last block, up to `now_us`, as a clip
  // taken now must end in it: libwebrtc hands over no blocks while a call is
  // silent, so a clip pressed long after the last sound otherwise ended with
  // that sound. A pause (SetWriting) within it is left out, as in WriteCall.
  // Called just before a clip is taken.
  void CatchUp(int64_t now_us);

  // Frames a snapshot would hold now.
  int64_t Frames();

  // The newest call audio, interleaved stereo, with the mic mixed into both
  // channels where it was recorded. Returns the frames written.
  int64_t Snapshot(int16_t* out, int64_t max_frames);

  // What each lane has taken in since it was last emptied, for the log
  // beside a clip (a bug report about one is otherwise blind): per lane,
  // call first, kStatsPerLane values in the order of LaneStats; then where
  // the last snapshot put the mic, frames before the call's end, and how
  // many mic frames it mixed in.
  static constexpr int kStatsPerLane = 7;
  static constexpr int kStatsCount = kStatsPerLane * 2 + 2;
  void Stats(int64_t* out);

 private:
  struct LaneStats {
    int64_t blocks = 0;
    // Frames kept from blocks, and frames of quiet filled in between them.
    int64_t kept = 0;
    int64_t quiet = 0;
    int64_t gaps = 0;
    int64_t longest_gap_us = 0;
    // The rate of the last block, and how often it changed.
    int64_t rate = 0;
    int64_t rate_changes = 0;
  };

  // One channel brought to kRate.
  struct Converter {
    int rate = 0;
    // One of filters, or none at kRate.
    RateConverter* filter = nullptr;
    // For 8, 16 and 32 kHz, built by Configure on Dart's thread: building one
    // on the audio thread, as the rate changed, allocated there.
    std::unique_ptr<RateConverter> filters[3];
    void Build();
    // False for a rate libwebrtc's processing never runs at.
    bool Ensure(int new_rate);
    // Writes frames * kRate / rate samples.
    void Run(const float* in, int frames, float* out);
  };

  struct Lane {
    std::mutex lock;
    std::optional<ClipRing> ring;
    Converter convert[2];
    // When the last block arrived, or -1 before the first: where the
    // newest frame was heard, which a snapshot lines the lanes up by.
    int64_t end_us = -1;
    // How far the frames kept reach, on the same clock (-1 before the
    // first): each block adds its own length, whenever it arrives. Blocks
    // let through together after a stall then use up the time the stall
    // took, rather than it being kept as quiet before them (review 32,
    // finding 3). Never behind end_us.
    int64_t clock_us = -1;
    // paused_us_ as that block found it: what has been paused since is
    // skipped, not kept as quiet.
    int64_t paused_seen = 0;
    LaneStats stats;
    std::vector<float> left, right;
    std::vector<int16_t> frames;
  };

  // Keeps `converted` frames (left, and right for stereo) after filling a
  // gap the lane went silent for while writing stayed on.
  void Keep(Lane& lane, int converted, bool stereo, int block_frames,
            int rate, int64_t now_us);

  Lane call_;
  Lane mic_;
  // Where the last snapshot placed the mic, and the mic frames it mixed in
  // (Stats): none for a clip without the mic.
  int64_t last_offset_ = 0;
  int64_t last_mic_ = 0;
  std::atomic<bool> writing_{false};
  // When writing last stopped (-1 before it first did), and how long it has
  // been off in all: the pauses a quiet stretch across them leaves out.
  std::atomic<int64_t> stopped_us_{-1};
  std::atomic<int64_t> paused_us_{0};
};

}  // namespace rift

#endif  // RIFT_CALL_CLIP_CLIP_STORE_H_
