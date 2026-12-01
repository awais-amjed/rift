//! The Mac's audio devices and streams, for everything in this library that
//! plays or records sound on the Mac itself: the cues, the mic test, a
//! watched share's sound, the device lists and their changes. One place, so
//! a device chosen in settings means the same device to all of them and to
//! the call.
//!
//! # Device ids
//!
//! A device is chosen by the id WebRTC's Mac audio module lists it under —
//! the AudioEngine module flutter_webrtc runs on the Mac — so a choice saved
//! from the call's picker means the same device here. That id is CoreAudio's
//! `kAudioDevicePropertyDeviceUID`, which survives restarts and replugging.
//! WebRTC's own first entry has the id [`DEFAULT_ID`] (`"default"`) and follows
//! the system default; `None` means the same ([`means_default`]). WebRTC lists
//! only some devices (no aggregate or virtual ones), and [`list`] lists the
//! same ones in the same order and names them alike (`listing` has the rules).
//!
//! - [`list`]`(direction)`: every [`Device`] WebRTC would list (its UID, name,
//!   channels, rate, and CoreAudio's `AudioObjectID` for this session).
//! - [`find`]`(direction, uid)`: the listed device with that UID now, if any.
//! - [`default_device`]`(direction)`: the system default's `AudioObjectID`.
//! - [`is_alive`]`(id)`: false once a device is unplugged.
//!
//! # Playing
//!
//! [`Output::open`]`(target, format, hold)` starts a stream on a [`Target`]:
//! [`Target::Default`] plays on the system default and moves with it by
//! itself; [`Target::Device`] stays on one device until it goes.
//! [`Target::chosen`] turns a chosen id into a target (None if that device is
//! not there), and [`Target::chosen_or_default`] falls back to the default the
//! way Linux and Windows do. The stream takes 16-bit interleaved samples at
//! any rate ([`Format`]) and the system converts them to the device's; mono is
//! played on both sides. [`Output::write`] queues what fits of at most `hold`
//! (it never blocks), [`Output::queued_frames`] is what waits, which is what
//! `watching/sound/drift.rs` steers by, and [`Output::healthy`] turns false
//! once the device is gone or stops asking for sound, when the owner opens
//! another. Dropping it stops it.
//!
//! # Recording
//!
//! [`Input::open`]`(device, hold)` reads a device's first channel, 16-bit, at
//! the device's own rate ([`Input::rate`]): CoreAudio does not convert the
//! rate of what it records. [`Resampler`] takes it to another rate.
//! [`Input::read`] takes what has been recorded; [`Input::healthy`] as above.
//! Neither stream changes anything device-wide (rate, buffer size, exclusive
//! use), so a call's engine on the same device is not disturbed.
//! [`microphone`] says whether macOS lets Rift record at all: a process it
//! refuses still opens the device and is handed silence.
//!
//! # Changes
//!
//! [`changes`]`()` hands a receiver of every [`Change`] from then on: a device
//! added or removed, the default input or output moved. They come in bursts;
//! settle before acting (`device_watch` waits 250 ms).
//!
//! # Below that
//!
//! The real-time callbacks neither lock nor allocate: they meet the owner's
//! thread in a [`ring`] of atomics, which other real-time producers (a capture
//! callback) can use the same way. [`property`] reads a CoreAudio property of
//! plain data, a string or a list of ids, and `sys` holds the declarations,
//! each checked against the SDK (`layout_check.c`); add to it rather than
//! declaring CoreAudio again elsewhere.
//!
//! The pure parts (`listing`, `ring`, `resample`) are compiled for the
//! laptop's tests too; the rest only for the Mac.

#![cfg_attr(not(target_os = "macos"), allow(dead_code))]

mod listing;
mod resample;
mod ring;

#[cfg(target_os = "macos")]
mod changes;
#[cfg(target_os = "macos")]
mod devices;
#[cfg(target_os = "macos")]
mod input;
#[cfg(target_os = "macos")]
mod output;
#[cfg(target_os = "macos")]
mod permission;
#[cfg(target_os = "macos")]
pub(crate) mod sys;
#[cfg(target_os = "macos")]
mod unit;

// The whole API, used or not by this workstream's own callers yet: the others
// build on it.
#[allow(unused_imports)]
pub(crate) use listing::{means_default, Direction, DEFAULT_ID};
pub(crate) use resample::Resampler;
#[allow(unused_imports)]
pub(crate) use ring::{ring, Reader, Writer};

#[cfg(target_os = "macos")]
#[allow(unused_imports)]
pub(crate) use changes::{changes, Change};
#[cfg(target_os = "macos")]
#[allow(unused_imports)]
pub(crate) use devices::{default_device, find, is_alive, list, name_of, Device};
#[cfg(target_os = "macos")]
pub(crate) use input::Input;
#[cfg(target_os = "macos")]
pub(crate) use output::{Format, Output, Target};
#[cfg(target_os = "macos")]
pub(crate) use permission::{microphone, Microphone};

/// Reading CoreAudio properties: [`get`](property::get) for plain data,
/// [`string`](property::string) for a CFString, [`list_of`](property::list_of)
/// for a list of object ids, at an [`address`](property::address) or a
/// [`global`](property::global) one.
#[cfg(target_os = "macos")]
pub(crate) mod property {
    #[allow(unused_imports)]
    pub(crate) use super::devices::{address, get, global, list_of, string};
}
