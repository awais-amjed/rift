// The noise filter, the mic volume and the call clips' tap
// (native/noise_filter, native/call_clip). They are built into the Rust
// library (rust/build.rs) rather than here, and put on flutter_webrtc's
// audio processing by this call once the plugins are registered, as the
// Linux and Windows runners put theirs on libwebrtc's. Dart reaches them
// through dart:ffi (NoiseFilter, MicVolume, CallClipNative).
#import <Foundation/Foundation.h>

void rift_audio_processing_install(void);
