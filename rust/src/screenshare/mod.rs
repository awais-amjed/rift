//! Desktop screen sharing: the machinery behind `crate::api::screenshare`.
//!
//! Kept out of `api` so the bridge generator, which scans that module tree,
//! never sees any of it. Everything here is `cfg(desktop)` (see build.rs)
//! except the pure helpers, which are compiled and tested everywhere.
#[cfg(desktop)]
pub(crate) mod capture;
#[cfg(target_os = "linux")]
mod capture_pw;
#[cfg(target_os = "macos")]
mod capture_sck;
#[cfg(target_os = "windows")]
mod capture_wgc;
#[cfg(desktop)]
pub(crate) mod encoder;
#[cfg(any(target_os = "windows", test))]
mod cursor_shape;
#[cfg(any(target_os = "windows", test))]
mod exclusive;
#[cfg_attr(not(desktop), allow(dead_code))]
mod first_probe;
#[cfg(desktop)]
mod frames;
#[cfg(any(target_os = "windows", test))]
mod game_mouse;
#[cfg(gpu_encoder)]
mod gpu_feed;
#[cfg_attr(not(desktop), allow(dead_code))]
mod latest;
#[cfg(target_os = "macos")]
mod mac_share;
#[cfg_attr(not(desktop), allow(dead_code))]
mod pacer;
#[cfg(desktop)]
pub(crate) mod picker;
#[cfg(target_os = "macos")]
mod picker_mac;
mod pixels;
#[cfg(desktop)]
mod priority;
#[cfg(target_os = "linux")]
pub(crate) mod portal;
#[cfg(target_os = "linux")]
pub(crate) mod pw_stream;
#[cfg(any(target_os = "windows", test))]
pub(crate) mod window_app;
#[cfg(gpu_encoder)]
mod rate_gate;
pub(crate) mod resolution;
#[cfg(desktop)]
pub(crate) mod send_report;
#[cfg(desktop)]
pub(crate) mod session;
#[cfg(desktop)]
pub(crate) mod sources;
#[cfg(desktop)]
pub(crate) mod stats_read;
#[cfg(gpu_encoder)]
mod step_down;
#[cfg(any(target_os = "windows", target_os = "linux"))]
pub(crate) mod thumbnail;
#[cfg_attr(not(desktop), allow(dead_code))]
mod still;
#[cfg_attr(not(desktop), allow(dead_code))]
mod stops;
#[cfg_attr(not(desktop), allow(dead_code))]
mod tick_report;
#[cfg(desktop)]
mod track;
#[cfg(target_os = "windows")]
mod window_win;
#[cfg(target_os = "linux")]
mod window_x11;

#[cfg(all(test, desktop))]
mod bench_test;
#[cfg(all(test, gpu_encoder))]
mod climb_live_test;
#[cfg(all(test, gpu_encoder))]
pub(crate) mod gpu_live_test;
#[cfg(all(test, desktop))]
pub(crate) mod live_test;
