pub mod api;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod audio_endpoints;
mod blob_cipher;
mod call_clip;
#[cfg(desktop)]
mod clips;
// The Mac's devices and streams, shared by everything below that plays or
// records there; its pure parts are tested on any computer.
#[cfg(any(target_os = "macos", test))]
mod coreaudio;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod cue;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod device_watch;
mod diagnostics;
#[cfg(any(target_os = "windows", target_os = "linux"))]
mod dpdfnet;
// DPDFNet is not built for the Mac yet: a stand-in whose model never loads,
// so the mic test falls back to RNNoise there as the call does.
#[cfg(target_os = "macos")]
#[path = "dpdfnet/unbuilt.rs"]
mod dpdfnet;
#[cfg(target_os = "windows")]
mod ducking;
mod frb_generated;
mod logging;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod mic_test;
#[cfg(target_os = "linux")]
mod pulse;
mod screenshare;
mod signatures;
#[cfg(desktop)]
mod sharing;
#[cfg(target_os = "windows")]
mod toast;
#[cfg(any(target_os = "windows", target_os = "linux"))]
mod updater;
#[cfg(desktop)]
mod watching;
