//! Watching a share through Rust instead of the call's own connection.
//!
//! A desktop watcher opens a second, receive-only LiveKit connection into the
//! call (`<user>~<device>_watch`, minted by the server only while that device's
//! voice connection is in the room), subscribes to the shares it watches and
//! nothing else, plays their sound, and hands each picture to the runner, which draws it into a
//! texture with a shader on the GPU. The call's connection, in flutter_webrtc,
//! decoded the picture, converted it to RGBA on the CPU and uploaded that,
//! which is most of what watching cost a player (`docs/gpu-codecs/STEP3_PLAN.md`).
//!
//! [`session`] is the connection; [`decode`] decodes its pictures on the GPU
//! where it can, and [`decoded`] hands the runner what libwebrtc decoded where
//! it does (on the Mac a [`pixel_buffer`] from VideoToolbox, as it is);
//! [`frames`] is where a picture waits for the runner; [`sound`]
//! plays the share's sound; [`stats`] reads what the stats card shows; [`pace`]
//! logs how evenly the pictures came; [`receive_report`] tells a sharer when
//! its picture is received badly. Desktop only (`cfg(desktop)`, build.rs),
//! as everything that talks to LiveKit from Rust is.
pub(crate) mod decode;
#[cfg(target_os = "macos")]
#[path = "decoded/macos.rs"]
mod decoded;
#[cfg(not(target_os = "macos"))]
#[path = "decoded/elsewhere.rs"]
mod decoded;
pub(crate) mod frames;
#[cfg(test)]
mod live_test;
pub(crate) mod pace;
#[cfg(target_os = "macos")]
pub(crate) mod pixel_buffer;
pub(crate) mod receive_report;
pub(crate) mod session;
pub(crate) mod sound;
pub(crate) mod stats;
