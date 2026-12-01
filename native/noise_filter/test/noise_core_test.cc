// The noise filter's core without libwebrtc: what the glue of each platform
// (noise_filter.cc, noise_filter_mac.mm) hands blocks to, driven through the
// same exported functions Dart calls. Run by native/noise_filter/test.sh.
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

#include "../noise_core.h"
#include "../noise_filter.h"

namespace {

int g_failed = 0;

#define CHECK(cond)                                                  \
  do {                                                               \
    if (!(cond)) {                                                   \
      std::fprintf(stderr, "%s:%d: CHECK(%s)\n", __FILE__, __LINE__, \
                   #cond);                                           \
      ++g_failed;                                                    \
    }                                                                \
  } while (0)

constexpr double kPi = 3.14159265358979323846;

// One 10 ms block at `rate` of a 440 Hz tone, in libwebrtc's S16 float range.
std::vector<float> Tone(int rate, int64_t start) {
  const int frames = rate / 100;
  std::vector<float> out(frames);
  for (int i = 0; i < frames; ++i) {
    out[i] = 8000.0 * std::sin(2 * kPi * 440.0 * (start + i) / rate);
  }
  return out;
}

double Rms(const std::vector<float>& block) {
  double sum = 0;
  for (float s : block) sum += static_cast<double>(s) * s;
  return std::sqrt(sum / block.size());
}

bool Silent(const std::vector<float>& block) {
  for (float s : block) {
    if (s != 0.0f) return false;
  }
  return true;
}

// Runs `blocks` blocks of the tone through the core and returns the last.
std::vector<float> Run(rift::NoiseCore* core, int rate, int blocks,
                       int64_t* at) {
  std::vector<float> block;
  for (int i = 0; i < blocks; ++i) {
    block = Tone(rate, *at);
    *at += rate / 100;
    rift::NoiseCoreProcess(core, static_cast<int>(block.size()), block.data());
  }
  return block;
}

}  // namespace

int main() {
  // Nothing is reached before the glue puts a core on.
  CHECK(rift_noise_filter_available() == 0);
  CHECK(!rift::NoiseCoreInstalled());
  rift_noise_filter_set_gain(0);  // no core yet: nothing to do, no crash

  rift::NoiseCore* core = rift::InstallNoiseCore();
  CHECK(core != nullptr);
  CHECK(rift::InstallNoiseCore() == core);
  CHECK(rift::NoiseCoreInstalled());
  CHECK(rift_noise_filter_available() == 1);
  rift::NoiseCoreRestart(core);

  int64_t at = 0;
  const double tone = Rms(Tone(48000, 0));

  // As it is: no model, volume 1, the tone comes through at its level.
  std::vector<float> out = Run(core, 48000, 5, &at);
  CHECK(std::fabs(Rms(out) - tone) < tone * 0.05);

  // RNNoise picked before its weights are here passes the voice on as it is.
  rift_noise_filter_set_model(1);
  out = Run(core, 48000, 5, &at);
  CHECK(std::fabs(Rms(out) - tone) < tone * 0.05);
  rift_noise_filter_set_model(0);

  // The mic volume's foot is silence, once the limiter's look-ahead is out.
  rift_noise_filter_set_gain(0);
  out = Run(core, 48000, 2, &at);
  CHECK(Silent(out));
  // Half: 6 dB down.
  rift_noise_filter_set_gain(0.5f);
  out = Run(core, 48000, 5, &at);
  CHECK(std::fabs(Rms(out) - tone / 2) < tone * 0.05);
  // Nonsense is taken as 1, never as silence or a blast.
  rift_noise_filter_set_gain(NAN);
  out = Run(core, 48000, 5, &at);
  CHECK(std::fabs(Rms(out) - tone) < tone * 0.05);

  // Push-to-talk with the key up: one block fades, the next is silence; the
  // key down brings the voice back.
  rift_noise_filter_set_silenced(1);
  out = Run(core, 48000, 1, &at);
  CHECK(!Silent(out));
  out = Run(core, 48000, 1, &at);
  CHECK(Silent(out));
  rift_noise_filter_set_silenced(0);
  Run(core, 48000, 1, &at);
  out = Run(core, 48000, 1, &at);
  CHECK(std::fabs(Rms(out) - tone) < tone * 0.05);

  // A Bluetooth headset's 16 kHz goes through the same steps.
  rift::NoiseCoreRestart(core);
  rift_noise_filter_set_gain(0);
  out = Run(core, 16000, 3, &at);
  CHECK(out.size() == 160);
  CHECK(Silent(out));
  rift_noise_filter_set_gain(1);

  // No model ran, so there is nothing to time.
  int64_t timings[4] = {-1, -1, -1, -1};
  rift_noise_filter_take_timings(timings);
  CHECK(timings[0] == 0 && timings[1] == 0 && timings[2] == 0);

  // Weights that are not RNNoise's are refused, and no state is made.
  const char junk[64] = {1, 2, 3};
  CHECK(rift_noise_filter_set_rnnoise(junk, sizeof junk) == 0);
  CHECK(rift_noise_filter_rnnoise_create() == nullptr);

  if (g_failed == 0) std::printf("noise core: all passed\n");
  return g_failed == 0 ? 0 : 1;
}
