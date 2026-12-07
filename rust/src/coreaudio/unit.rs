//! One of Apple's output units (AUHAL), owned: stopped and disposed of when
//! dropped. `output` and `input` build their streams on it.

use super::sys::*;
use std::ffi::c_void;
use std::mem::size_of;
use std::ptr;

pub(super) struct Unit {
    raw: AudioUnit,
    initialized: bool,
    started: bool,
}

impl Unit {
    /// A new unit of `sub_type`: `kAudioUnitSubType_DefaultOutput`, which
    /// plays on the system default and follows it, or
    /// `kAudioUnitSubType_HALOutput`, which is pointed at one device.
    pub(super) fn new(sub_type: u32) -> Result<Unit, String> {
        let description = AudioComponentDescription {
            componentType: kAudioUnitType_Output,
            componentSubType: sub_type,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0,
        };
        // SAFETY: a valid description; a null start searches from the first.
        let component = unsafe { AudioComponentFindNext(ptr::null_mut(), &description) };
        if component.is_null() {
            return Err("no audio output unit".to_string());
        }
        let mut raw: AudioUnit = ptr::null_mut();
        // SAFETY: a component just found, and a place for the instance.
        check("making the audio unit", unsafe {
            AudioComponentInstanceNew(component, &mut raw)
        })?;
        Ok(Unit {
            raw,
            initialized: false,
            started: false,
        })
    }

    pub(super) fn raw(&self) -> AudioUnit {
        self.raw
    }

    /// Sets a property to the plain value `value`.
    pub(super) fn set<T>(
        &self,
        what: &str,
        property: u32,
        scope: u32,
        element: u32,
        value: &T,
    ) -> Result<(), String> {
        // SAFETY: `value` is `size_of::<T>()` readable bytes, which is the
        // property's type for every caller here.
        check(what, unsafe {
            AudioUnitSetProperty(
                self.raw,
                property,
                scope,
                element,
                (value as *const T).cast::<c_void>(),
                size_of::<T>() as u32,
            )
        })
    }

    /// A property of plain type `T`.
    pub(super) fn get<T: Copy + Default>(
        &self,
        what: &str,
        property: u32,
        scope: u32,
        element: u32,
    ) -> Result<T, String> {
        let mut value = T::default();
        let mut size = size_of::<T>() as u32;
        // SAFETY: `value` is `size` writable bytes.
        check(what, unsafe {
            AudioUnitGetProperty(
                self.raw,
                property,
                scope,
                element,
                (&mut value as *mut T).cast::<c_void>(),
                &mut size,
            )
        })?;
        Ok(value)
    }

    pub(super) fn initialize(&mut self) -> Result<(), String> {
        // SAFETY: a unit of ours, configured.
        check("setting the audio unit up", unsafe {
            AudioUnitInitialize(self.raw)
        })?;
        self.initialized = true;
        Ok(())
    }

    pub(super) fn start(&mut self) -> Result<(), String> {
        // SAFETY: an initialized unit of ours.
        check("starting the device", unsafe {
            AudioOutputUnitStart(self.raw)
        })?;
        self.started = true;
        Ok(())
    }
}

impl Drop for Unit {
    fn drop(&mut self) {
        // SAFETY: a unit of ours, taken down in the order it was put up.
        // Stopping waits for a render in progress to finish, so nothing calls
        // back into what the owner frees after this.
        unsafe {
            if self.started {
                AudioOutputUnitStop(self.raw);
            }
            if self.initialized {
                AudioUnitUninitialize(self.raw);
            }
            AudioComponentInstanceDispose(self.raw);
        }
    }
}

/// 16-bit signed interleaved PCM at `rate` with `channels`.
pub(super) fn pcm16(rate: f64, channels: u32) -> AudioStreamBasicDescription {
    AudioStreamBasicDescription {
        mSampleRate: rate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2 * channels,
        mFramesPerPacket: 1,
        mBytesPerFrame: 2 * channels,
        mChannelsPerFrame: channels,
        mBitsPerChannel: 16,
        mReserved: 0,
    }
}

/// `status` as an error naming `what` failed, or Ok for `noErr`. CoreAudio's
/// codes are often four characters, shown as such.
pub(super) fn check(what: &str, status: OSStatus) -> Result<(), String> {
    if status == 0 {
        return Ok(());
    }
    let bytes = status.to_be_bytes();
    if bytes.iter().all(|b| b.is_ascii_graphic() || *b == b' ') {
        Err(format!(
            "{what} failed: '{}'",
            String::from_utf8_lossy(&bytes)
        ))
    } else {
        Err(format!("{what} failed: {status}"))
    }
}
