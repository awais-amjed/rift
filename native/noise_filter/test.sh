#!/usr/bin/env bash
# Builds and runs the noise filter core's tests, without libwebrtc: the core
# is plain C++, and the glue to libwebrtc is noise_filter.cc (Linux and
# Windows) or noise_filter_mac.mm (the Mac).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
rnnoise="$here/../../third_party/rnnoise"
out="${TMPDIR:-/tmp}/rift_noise_core_test"
objs="$out.objs"
mkdir -p "$objs"
for src in celt_lpc denoise kiss_fft nnet nnet_default parse_lpcnet_weights \
    pitch rnn rnnoise_data rnnoise_tables; do
  cc -c -O2 -w -DDISABLE_DEBUG_FLOAT -DUSE_WEIGHTS_FILE \
    -I"$rnnoise/include" -I"$rnnoise/src" "$rnnoise/src/$src.c" \
    -o "$objs/$src.o"
done
c++ -std=c++17 -O1 -g -fsanitize=address,undefined -Wall -Wextra \
  -I"$rnnoise/include" \
  "$here/test/noise_core_test.cc" "$here/noise_core.cc" "$here/limiter.cc" \
  "$here/rate_converter.cc" "$here/../call_clip/call_clip_core.cc" \
  "$here/../call_clip/clip_store.cc" "$objs"/*.o -lm -o "$out"
"$out"
