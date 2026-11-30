// The clip store's own tests: the ring, the rates it takes in, the mic lined
// up with the call, and Dart reconfiguring it while the audio thread writes.
// Run by native/call_clip/test.sh (no libwebrtc needed).
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

#include "../clip_ring.h"
#include "../clip_store.h"

namespace {

int g_failed = 0;

#define CHECK(cond)                                              \
  do {                                                           \
    if (!(cond)) {                                               \
      std::fprintf(stderr, "%s:%d: CHECK(%s)\n", __FILE__, __LINE__, \
                   #cond);                                       \
      ++g_failed;                                                \
    }                                                            \
  } while (0)

constexpr double kPi = 3.14159265358979323846;

// One 10 ms block of a call at `rate`: channel-planar, left then right, in
// libwebrtc's S16 float range.
std::vector<float> Block(int rate, double left_hz, double right_hz,
                         int64_t start) {
  const int frames = rate / 100;
  std::vector<float> out(frames * 2);
  for (int i = 0; i < frames; ++i) {
    const double t = static_cast<double>(start + i) / rate;
    out[i] = left_hz > 0 ? 10000.0 * std::sin(2 * kPi * left_hz * t) : 0;
    out[frames + i] =
        right_hz > 0 ? 10000.0 * std::sin(2 * kPi * right_hz * t) : 0;
  }
  return out;
}


// Zero crossings of one channel of interleaved stereo, per second.
double CrossingsPerSecond(const std::vector<int16_t>& pcm, int channel,
                          int64_t from, int64_t to) {
  int crossings = 0;
  for (int64_t i = from + 1; i < to; ++i) {
    const int a = pcm[(i - 1) * 2 + channel];
    const int b = pcm[i * 2 + channel];
    if ((a < 0) != (b < 0)) ++crossings;
  }
  return crossings * 48000.0 / static_cast<double>(to - from);
}

double Rms(const std::vector<int16_t>& pcm, int channel, int64_t from,
           int64_t to) {
  double sum = 0;
  for (int64_t i = from; i < to; ++i) {
    const double v = pcm[i * 2 + channel];
    sum += v * v;
  }
  return std::sqrt(sum / static_cast<double>(to - from));
}

void RingWraps() {
  rift::ClipRing ring(4, 2);
  const int16_t a[] = {1, 1, 2, 2, 3, 3};
  ring.Write(a, 3);
  CHECK(ring.Size() == 3);
  const int16_t b[] = {4, 4, 5, 5, 6, 6};
  ring.Write(b, 3);
  CHECK(ring.Size() == 4);
  CHECK(ring.Written() == 6);
  int16_t out[8] = {};
  CHECK(ring.CopyNewest(out, 4) == 4);
  CHECK(out[0] == 3 && out[2] == 4 && out[4] == 5 && out[6] == 6);
  CHECK(ring.CopyNewest(out, 2) == 2);
  CHECK(out[0] == 5 && out[2] == 6);
}

void RingResizeKeepsNewest() {
  rift::ClipRing ring(10, 1);
  for (int16_t i = 0; i < 10; ++i) ring.Write(&i, 1);
  rift::ClipRing smaller = ring.Resized(4);
  CHECK(smaller.Size() == 4);
  int16_t out[4] = {};
  smaller.CopyNewest(out, 4);
  CHECK(out[0] == 6 && out[3] == 9);
  rift::ClipRing larger = ring.Resized(20);
  CHECK(larger.Size() == 10);
}

// A long silence is a span, read back as zeros over what the ring held, and
// spans written over are forgotten.
void RingSilenceSpans() {
  rift::ClipRing ring(20000, 1);
  std::vector<int16_t> sevens(20000, 7), nines(3000, 9), fives(100, 5);
  ring.Write(sevens.data(), 20000);
  ring.WriteSilence(6000);
  ring.Write(nines.data(), 3000);
  std::vector<int16_t> out(20000, -1);
  CHECK(ring.CopyNewest(out.data(), 20000) == 20000);
  CHECK(out[0] == 7 && out[10999] == 7);
  CHECK(out[11000] == 0 && out[16999] == 0);
  CHECK(out[17000] == 9 && out[19999] == 9);
  // A second span beside the first, and a read of only the newest frames.
  ring.WriteSilence(5000);
  ring.Write(fives.data(), 100);
  CHECK(ring.CopyNewest(out.data(), 5200) == 5200);
  CHECK(out[0] == 9 && out[99] == 9 && out[100] == 0 && out[5099] == 0);
  CHECK(out[5100] == 5);
  CHECK(ring.CopyNewest(out.data(), 20000) == 20000);
  CHECK(out[5899] == 7 && out[5900] == 0 && out[11899] == 0);
  CHECK(out[11900] == 9 && out[14899] == 9 && out[14900] == 0);
  // Sound written over a span is read as sound.
  std::vector<int16_t> threes(19000, 3);
  ring.Write(threes.data(), 19000);
  CHECK(ring.CopyNewest(out.data(), 20000) == 20000);
  CHECK(out[0] == 0 && out[899] == 0 && out[900] == 5 && out[999] == 5);
  CHECK(out[1000] == 3 && out[19999] == 3);
  // Longer than the ring: all of it silence, and so after a resize.
  ring.WriteSilence(100000);
  CHECK(ring.Size() == 20000);
  CHECK(ring.CopyNewest(out.data(), 20000) == 20000);
  bool silent = true;
  for (int16_t v : out) silent = silent && v == 0;
  CHECK(silent);
  ring.Write(fives.data(), 100);
  rift::ClipRing larger = ring.Resized(40000);
  std::vector<int16_t> big(40000, -1);
  CHECK(larger.CopyNewest(big.data(), 40000) == 20000);
  CHECK(big[0] == 0 && big[19899] == 0 && big[19900] == 5);
  // Many short silences between bits of sound: more spans than fit if none
  // were ever forgotten, each still read as silence.
  rift::ClipRing small(48000, 1);
  for (int i = 0; i < 1000; ++i) {
    small.Write(fives.data(), 1);
    small.WriteSilence(rift::ClipRing::kSpanFrames);
  }
  std::vector<int16_t> tail(48000, -1);
  CHECK(small.CopyNewest(tail.data(), 48000) == 48000);
  int sound = 0, other = 0;
  for (int16_t v : tail) {
    if (v == 5) ++sound;
    else if (v != 0) ++other;
  }
  // Each 4801 frames apart, the newest 4800 from the end: nine fit.
  CHECK(sound == 9);
  CHECK(other == 0);
}

void OffWritesNothing() {
  rift::ClipStore store;
  auto block = Block(48000, 1000, 1000, 0);
  store.WriteCall(block.data(), 480, 48000, 2, 0);
  CHECK(store.Frames() == 0);
  store.Configure(30, false);
  store.WriteCall(block.data(), 480, 48000, 2, 0);
  CHECK(store.Frames() == 0);  // configured but not writing yet
  store.SetWriting(true, 0);
  store.WriteCall(block.data(), 480, 48000, 2, 0);
  CHECK(store.Frames() == 480);
  store.Configure(0, false);
  CHECK(store.Frames() == 0);
}

// A tone in at 16 kHz and then 32 kHz comes out at 48 kHz at its own pitch,
// with left staying left.
void RatesKeepPitchAndSide() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int rate : {16000, 32000}) {
    for (int64_t f = 0; f < rate; f += rate / 100) {
      auto block = Block(rate, 1000, 0, f);
      store.WriteCall(block.data(), rate / 100, rate, 2, now);
      now += 10000;
    }
  }
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(n >= 95000 && n <= 96000);
  // The middle of each second, clear of the filter's start.
  const double first = CrossingsPerSecond(pcm, 0, 12000, 36000);
  const double second = CrossingsPerSecond(pcm, 0, n - 36000, n - 12000);
  CHECK(std::fabs(first - 2000) < 20);
  CHECK(std::fabs(second - 2000) < 20);
  CHECK(Rms(pcm, 0, 12000, 36000) > 5000);
  CHECK(Rms(pcm, 1, 12000, 36000) < 50);
}

// A mono call (one channel) is heard in both ears.
void MonoGoesToBoth() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto block = Block(48000, 500, 0, f);
    store.WriteCall(block.data(), 480, 48000, 1, now);
    now += 10000;
  }
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(Rms(pcm, 0, 0, n) > 5000);
  CHECK(Rms(pcm, 1, 0, n) > 5000);
}

// The mic stops (muted) while the call goes on: what it said stays where it
// was said, not slid up to the end of the clip.
void MicLinesUpWithTheCall() {
  rift::ClipStore store;
  store.Configure(30, true);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000 * 2; f += 480) {
    auto call = Block(48000, 0, 0, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    if (f < 24000) {
      auto mic = Block(16000, 700, 0, f / 3);
      store.WriteMic(mic.data(), 160, 16000, now);
    }
    now += 10000;
  }
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(n == 96000);
  CHECK(Rms(pcm, 0, 2400, 20000) > 3000);
  CHECK(Rms(pcm, 1, 2400, 20000) > 3000);
  CHECK(Rms(pcm, 0, 30000, n) < 50);
}

// Without the mic chosen, its frames are not kept.
void MicLeftOutUnlessChosen() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 0, 0, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    auto mic = Block(48000, 700, 0, f);
    store.WriteMic(mic.data(), 480, 48000, now);
    now += 10000;
  }
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(Rms(pcm, 0, 0, n) < 50);
}

// Paused (Rift rejoining) and resumed: the pause is not filled with minutes
// of silence that push the older call out.
void PauseIsNotFilled() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  store.SetWriting(false, now);
  now += 20 * 1000000;
  store.SetWriting(true, now);
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  CHECK(store.Frames() == 96000);
}

// The call goes quiet and libwebrtc stops handing over blocks; then Rift
// rejoins, and the call stays quiet a while longer. The quiet on both sides
// of the pause is still part of the call and is kept: without it, audio from
// minutes earlier was joined straight onto what came after the rejoin (live
// check, Nov 21). Only the pause itself is skipped.
void QuietAroundPauseIsKept() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  now += 5 * 1000000;
  store.SetWriting(false, now);
  now += 20 * 1000000;
  store.SetWriting(true, now);
  now += 3 * 1000000;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  CHECK(store.Frames() == 48000 * 10);
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(Rms(pcm, 0, 0, 48000) > 5000);
  CHECK(Rms(pcm, 0, 48000 + 2400, 48000 * 9 - 2400) < 50);
  CHECK(Rms(pcm, 0, 48000 * 9, n) > 5000);
}

// The call has been quiet since a tone ended, so libwebrtc has handed over
// nothing since. A clip taken now ends in that quiet: without it, a clip
// pressed minutes after the last sound held that sound (win11 live check,
// Nov 21).
void QuietUntilNowIsKept() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000 * 10; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  now += 15 * 1000000;
  store.CatchUp(now);
  // The last block is stamped at 9.99 s: the quiet runs from there.
  CHECK(store.Frames() == 48000 * 25 + 480);
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(Rms(pcm, 0, 0, 48000 * 10 - 2400) > 5000);
  CHECK(Rms(pcm, 0, 48000 * 10, n) < 50);

  // A block after the catch-up is not preceded by the same quiet twice.
  now += 10000;
  auto call = Block(48000, 1000, 1000, 0);
  store.WriteCall(call.data(), 480, 48000, 2, now);
  CHECK(store.Frames() == 48000 * 25 + 960);
}

// Caught up while Rift rejoins: the quiet before the pause is kept, and the
// pause is not, nor counted again by the first block after it.
void CatchUpSkipsThePause() {
  rift::ClipStore store;
  store.Configure(60, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000 * 5; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  now += 2 * 1000000;
  store.SetWriting(false, now);
  now += 20 * 1000000;
  store.CatchUp(now);
  CHECK(store.Frames() == 48000 * 7 + 480);
  store.SetWriting(true, now);
  now += 3 * 1000000;
  store.CatchUp(now);
  CHECK(store.Frames() == 48000 * 10 + 480);
  now += 1 * 1000000;
  auto call = Block(48000, 1000, 1000, 0);
  store.WriteCall(call.data(), 480, 48000, 2, now);
  CHECK(store.Frames() == 48000 * 11 + 480);
}

// Rift rejoins twice with no block from the call between (it stayed
// quiet): both pauses are skipped, not only the last.
void TwoPausesWithoutABlock() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  now += 2 * 1000000;
  store.SetWriting(false, now);
  now += 10 * 1000000;
  store.SetWriting(true, now);
  now += 1 * 1000000;
  store.SetWriting(false, now);
  now += 10 * 1000000;
  store.SetWriting(true, now);
  now += 3 * 1000000;
  auto call = Block(48000, 1000, 1000, 0);
  store.WriteCall(call.data(), 480, 48000, 2, now);
  // 1 s of tone, 6 s of quiet (2 + 1 + 3), the block.
  CHECK(store.Frames() == 48000 * 7 + 480);
}

// The mic goes quiet (muted), the call plays on, Rift rejoins, the call
// plays on again. The mic stays where it was said: the pause the call
// skipped is not counted between them.
void MicAcrossAPause() {
  rift::ClipStore store;
  store.Configure(30, true);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000 * 2; f += 480) {
    auto call = Block(48000, 0, 0, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    if (f < 48000) {
      auto mic = Block(48000, 700, 0, f);
      store.WriteMic(mic.data(), 480, 48000, now);
    }
    now += 10000;
  }
  store.SetWriting(false, now);
  now += 3 * 1000000;
  store.SetWriting(true, now);
  for (int64_t f = 0; f < 48000; f += 480) {
    auto call = Block(48000, 0, 0, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(n == 48000 * 3);
  CHECK(Rms(pcm, 0, 2400, 45600) > 3000);
  CHECK(Rms(pcm, 0, 50400, n) < 50);
}

// Shrinking the length keeps the newest audio.
void ShorterKeepsNewest() {
  rift::ClipStore store;
  store.Configure(60, false);
  store.SetWriting(true, 0);
  int64_t now = 0;
  for (int64_t f = 0; f < 48000 * 40; f += 480) {
    // A quiet first 10 s, then a tone: the newest 30 s are all tone.
    auto call = Block(48000, f < 480000 ? 0 : 1000, 0, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
    now += 10000;
  }
  store.Configure(30, false);
  CHECK(store.Frames() == 48000 * 30);
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(Rms(pcm, 0, 0, 48000) > 5000);
  CHECK(n == 48000 * 30);
}

// Dart reconfigures while the audio thread writes: nothing breaks (run under
// ThreadSanitizer by test.sh).
// A playout device that asks for 80 ms at a time gets eight blocks back to
// back, then nothing for 80 ms: none of that is quiet. Each burst once wrote
// 70 ms of silence before it (review 32, finding 3).
void BurstsAreNotQuiet() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0, f = 0;
  for (int burst = 0; burst < 100; ++burst) {
    for (int i = 0; i < 8; ++i, f += 480) {
      auto call = Block(48000, 1000, 1000, f);
      store.WriteCall(call.data(), 480, 48000, 2, now);
    }
    now += 80000;
  }
  CHECK(store.Frames() == f);
  std::vector<int64_t> stats(rift::ClipStore::kStatsCount);
  store.Stats(stats.data());
  CHECK(stats[2] == 0);  // quiet frames
  std::vector<int16_t> pcm(store.Frames() * 2);
  const int64_t n = store.Snapshot(pcm.data(), store.Frames());
  CHECK(std::abs(CrossingsPerSecond(pcm, 0, 0, n) - 2000) < 10);
}

// The mic's thread starved for 80 ms beside a game: the device kept the
// sound, and libwebrtc hands it over at once. The first stall is still taken
// for quiet (nothing says a burst is coming), but what the burst puts ahead
// is used up by the next stall instead of adding to it.
void StallsDoNotAddUp() {
  rift::ClipStore store;
  store.Configure(30, true);
  store.SetWriting(true, 0);
  int64_t now = 0;
  auto mic = Block(48000, 700, 0, 0);
  for (int stall = 0; stall < 5; ++stall) {
    for (int i = 0; i < 50; ++i) {
      store.WriteMic(mic.data(), 480, 48000, now);
      now += 10000;
    }
    now += 70000;  // 8 blocks due, the first at the usual time
    for (int i = 0; i < 8; ++i) {
      store.WriteMic(mic.data(), 480, 48000, now);
    }
    now += 10000;
  }
  std::vector<int64_t> stats(rift::ClipStore::kStatsCount);
  store.Stats(stats.data());
  // Mic lane: one 70 ms gap kept as quiet, not five.
  CHECK(stats[rift::ClipStore::kStatsPerLane + 3] == 1);
  CHECK(stats[rift::ClipStore::kStatsPerLane + 2] == 48000 * 70 / 1000);
}

// A real quiet after a burst put the lane ahead is kept less the time the
// burst used up, so the lane still matches the wall clock.
void QuietAfterABurst() {
  rift::ClipStore store;
  store.Configure(30, false);
  store.SetWriting(true, 0);
  int64_t now = 0, f = 0;
  for (int i = 0; i < 10; ++i, f += 480) {
    auto call = Block(48000, 1000, 1000, f);
    store.WriteCall(call.data(), 480, 48000, 2, now);
  }
  // Ten blocks at 0: the frames reach 90 ms. A second of nothing, then a
  // block: 1 s since the first, less the 90 ms the burst held and the block's
  // own 10 ms, is quiet.
  now = 1000000;
  auto call = Block(48000, 1000, 1000, f);
  store.WriteCall(call.data(), 480, 48000, 2, now);
  std::vector<int64_t> stats(rift::ClipStore::kStatsCount);
  store.Stats(stats.data());
  CHECK(stats[2] == 48000 * 900 / 1000);
  CHECK(store.Frames() == 48000 + 480);
}

void ConfigureWhileWriting() {
  rift::ClipStore store;
  store.Configure(30, true);
  store.SetWriting(true, 0);
  std::atomic<bool> stop{false};
  std::thread audio([&] {
    int64_t now = 0;
    int64_t f = 0;
    while (!stop.load()) {
      auto call = Block(32000, 1000, 0, f);
      store.WriteCall(call.data(), 320, 32000, 2, now);
      store.WriteMic(call.data(), 320, 32000, now);
      f += 320;
      now += 10000;
    }
  });
  for (int i = 0; i < 300; ++i) {
    store.Configure(i % 3 == 0 ? 0 : (i % 3 == 1 ? 30 : 60), i % 2 == 0);
    const int64_t room = store.Frames();
    std::vector<int16_t> pcm(room * 2 + 2);
    CHECK(store.Snapshot(pcm.data(), room) <= room);
  }
  stop.store(true);
  audio.join();
}

}  // namespace

// The log's "mic mixed in" counts what was mixed: none for a mic silent for
// longer than the clip, and none for a clip without the mic after one with.
void MixedCountIsWhatWasMixed() {
  rift::ClipStore store;
  store.Configure(30, true);
  store.SetWriting(true, 0);
  int64_t now = 0;
  auto block = Block(48000, 500, 0, 0);
  auto mic = Block(48000, 700, 0, 0);
  for (int i = 0; i < 100; ++i) {
    store.WriteCall(block.data(), 480, 48000, 2, now);
    store.WriteMic(mic.data(), 480, 48000, now);
    now += 10000;
  }
  std::vector<int64_t> stats(rift::ClipStore::kStatsCount);
  std::vector<int16_t> pcm(48000 * 30 * 2);
  store.Snapshot(pcm.data(), store.Frames());
  store.Stats(stats.data());
  CHECK(stats[15] == 48000);

  // The mic then muted for 40 s: everything it holds is from before a
  // 30 s clip starts.
  for (int i = 0; i < 4000; ++i) {
    store.WriteCall(block.data(), 480, 48000, 2, now);
    now += 10000;
  }
  store.Snapshot(pcm.data(), store.Frames());
  store.Stats(stats.data());
  CHECK(stats[15] == 0);
  CHECK(stats[14] > 48000 * 30);

  store.Configure(30, false);
  store.Snapshot(pcm.data(), store.Frames());
  store.Stats(stats.data());
  CHECK(stats[14] == 0 && stats[15] == 0);
}

int main() {
  RingWraps();
  RingResizeKeepsNewest();
  RingSilenceSpans();
  OffWritesNothing();
  RatesKeepPitchAndSide();
  MonoGoesToBoth();
  MicLinesUpWithTheCall();
  MicLeftOutUnlessChosen();
  PauseIsNotFilled();
  QuietAroundPauseIsKept();
  QuietUntilNowIsKept();
  CatchUpSkipsThePause();
  TwoPausesWithoutABlock();
  MicAcrossAPause();
  ShorterKeepsNewest();
  BurstsAreNotQuiet();
  StallsDoNotAddUp();
  QuietAfterABurst();
  ConfigureWhileWriting();
  MixedCountIsWhatWasMixed();
  if (g_failed == 0) std::printf("clip store: all passed\n");
  return g_failed == 0 ? 0 : 1;
}
