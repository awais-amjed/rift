//! The Mac's audio devices, read from CoreAudio and named as WebRTC's Mac
//! audio module names them (`listing` has its rules).

use super::listing::{self, Direction, Stream};
use super::sys::*;
use std::ffi::c_void;
use std::mem::size_of;
use std::ptr;

/// One device as the pickers know it.
#[derive(Clone, Debug)]
pub(crate) struct Device {
    /// CoreAudio's id for it this session, which `Input::open` and
    /// `Target::Device` take. Not what is saved: that is `uid`.
    #[allow(dead_code)]
    pub id: AudioObjectID,
    /// `kAudioDevicePropertyDeviceUID`: the id WebRTC lists it under, which
    /// stays the same across runs and reconnections.
    pub uid: String,
    /// What WebRTC calls it: its data source's name where it has one (the
    /// built-in output's "External Headphones"), else its own.
    pub name: String,
    /// Channels it carries in the direction asked, across its streams.
    pub channels: u32,
    /// The rate it runs at now.
    pub sample_rate: u32,
}

/// Every device WebRTC lists for `direction`, in its order, without its
/// "default" entry. Empty if CoreAudio would not answer.
pub(crate) fn list(direction: Direction) -> Vec<Device> {
    all_ids()
        .into_iter()
        .filter(|&id| is_listed(id, direction))
        .filter_map(|id| describe(id, direction))
        .collect()
}

/// The system's default device for `direction`, if there is one.
pub(crate) fn default_device(direction: Direction) -> Option<AudioObjectID> {
    let selector = match direction {
        Direction::Input => kAudioHardwarePropertyDefaultInputDevice,
        Direction::Output => kAudioHardwarePropertyDefaultOutputDevice,
    };
    get::<AudioObjectID>(kAudioObjectSystemObject, global(selector))
        .filter(|&id| id != kAudioObjectUnknown)
}

/// The listed device WebRTC knows as `uid`, if it is there now.
pub(crate) fn find(direction: Direction, uid: &str) -> Option<AudioObjectID> {
    all_ids()
        .into_iter()
        .filter(|&id| is_listed(id, direction))
        .find(|&id| string(id, global(kAudioDevicePropertyDeviceUID)).as_deref() == Some(uid))
}

/// Whether `id` is still a working device: false once it is unplugged.
pub(crate) fn is_alive(id: AudioObjectID) -> bool {
    get::<u32>(id, global(kAudioDevicePropertyDeviceIsAlive)).is_some_and(|alive| alive != 0)
}

/// A device's own name, for the log.
pub(crate) fn name_of(id: AudioObjectID) -> String {
    string(id, global(kAudioObjectPropertyName)).unwrap_or_default()
}

fn all_ids() -> Vec<AudioObjectID> {
    list_of(
        kAudioObjectSystemObject,
        global(kAudioHardwarePropertyDevices),
    )
}

fn is_listed(id: AudioObjectID, direction: Direction) -> bool {
    let transport = get::<u32>(id, global(kAudioDevicePropertyTransportType));
    let streams: Vec<Stream> = list_of(id, global(kAudioDevicePropertyStreams))
        .into_iter()
        .map(|stream| Stream {
            direction: get::<u32>(stream, global(kAudioStreamPropertyDirection)),
            terminal: get::<u32>(stream, global(kAudioStreamPropertyTerminalType)),
        })
        .collect();
    listing::listed(direction, transport, &streams)
}

fn describe(id: AudioObjectID, direction: Direction) -> Option<Device> {
    let uid = string(id, global(kAudioDevicePropertyDeviceUID))?;
    let scope = scope_of(direction);
    let name = data_source_name(id, scope)
        .or_else(|| string(id, global(kAudioObjectPropertyName)))
        .unwrap_or_default();
    let sample_rate = get::<f64>(id, global(kAudioDevicePropertyNominalSampleRate))
        .map_or(0, |rate| rate.round() as u32);
    Some(Device {
        id,
        uid,
        name,
        channels: channels(id, scope),
        sample_rate,
    })
}

fn scope_of(direction: Direction) -> u32 {
    match direction {
        Direction::Input => kAudioObjectPropertyScopeInput,
        Direction::Output => kAudioObjectPropertyScopeOutput,
    }
}

/// The name of the data source a device is on now, as WebRTC's label reads
/// it (`mac_audio_utils::GetDeviceLabel`).
fn data_source_name(id: AudioObjectID, scope: u32) -> Option<String> {
    let mut source = get::<u32>(id, address(kAudioDevicePropertyDataSource, scope))?;
    let mut name: CFStringRef = ptr::null();
    let mut translation = AudioValueTranslation {
        mInputData: (&mut source as *mut u32).cast(),
        mInputDataSize: size_of::<u32>() as u32,
        mOutputData: (&mut name as *mut CFStringRef).cast(),
        mOutputDataSize: size_of::<CFStringRef>() as u32,
    };
    let mut size = size_of::<AudioValueTranslation>() as u32;
    let address = address(kAudioDevicePropertyDataSourceNameForIDCFString, scope);
    // SAFETY: a translation whose buffers are the two locals above, sized
    // as declared; CoreAudio writes a retained CFString into `name`.
    let status = unsafe {
        AudioObjectGetPropertyData(
            id,
            &address,
            0,
            ptr::null(),
            &mut size,
            (&mut translation as *mut AudioValueTranslation).cast(),
        )
    };
    if status != 0 || name.is_null() {
        return None;
    }
    take_string(name)
}

/// Channels across a device's streams in `scope`.
fn channels(id: AudioObjectID, scope: u32) -> u32 {
    let address = address(kAudioDevicePropertyStreamConfiguration, scope);
    let Some(bytes) = raw(id, address) else {
        return 0;
    };
    if bytes.len() < size_of::<u32>() {
        return 0;
    }
    // An AudioBufferList: a count, then that many AudioBuffers from offset 8.
    let count = u32::from_ne_bytes(bytes[..4].try_into().unwrap()) as usize;
    (0..count)
        .filter_map(|index| {
            let at = 8 + index * size_of::<AudioBuffer>();
            bytes.get(at..at + 4)
        })
        .map(|field| u32::from_ne_bytes(field.try_into().unwrap()))
        .sum()
}

// ── Reading properties ─────────────────────────────────────

pub(crate) fn address(selector: u32, scope: u32) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress {
        mSelector: selector,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain,
    }
}

pub(crate) fn global(selector: u32) -> AudioObjectPropertyAddress {
    address(selector, kAudioObjectPropertyScopeGlobal)
}

/// A property of plain data (`u32`, `f64`, an id), or None if the object
/// does not have it.
pub(crate) fn get<T: Copy + Default>(
    id: AudioObjectID,
    address: AudioObjectPropertyAddress,
) -> Option<T> {
    let mut value = T::default();
    let mut size = size_of::<T>() as u32;
    // SAFETY: `value` is `size` writable bytes, and CoreAudio writes no more.
    let status = unsafe {
        AudioObjectGetPropertyData(
            id,
            &address,
            0,
            ptr::null(),
            &mut size,
            (&mut value as *mut T).cast::<c_void>(),
        )
    };
    (status == 0 && size as usize == size_of::<T>()).then_some(value)
}

/// A property's bytes, however long it is.
fn raw(id: AudioObjectID, address: AudioObjectPropertyAddress) -> Option<Vec<u8>> {
    let mut size = 0u32;
    // SAFETY: asks only for the size.
    let status = unsafe { AudioObjectGetPropertyDataSize(id, &address, 0, ptr::null(), &mut size) };
    if status != 0 {
        return None;
    }
    // u64 elements, so the list's 8-byte fields are aligned.
    let mut words = vec![0u64; (size as usize).div_ceil(8)];
    // SAFETY: `words` holds at least `size` bytes.
    let status = unsafe {
        AudioObjectGetPropertyData(
            id,
            &address,
            0,
            ptr::null(),
            &mut size,
            words.as_mut_ptr().cast(),
        )
    };
    if status != 0 {
        return None;
    }
    let bytes = words
        .iter()
        .flat_map(|word| word.to_ne_bytes())
        .take(size as usize);
    Some(bytes.collect())
}

/// A property that is a list of object ids.
pub(crate) fn list_of(
    id: AudioObjectID,
    address: AudioObjectPropertyAddress,
) -> Vec<AudioObjectID> {
    raw(id, address)
        .unwrap_or_default()
        .chunks_exact(size_of::<AudioObjectID>())
        .map(|chunk| AudioObjectID::from_ne_bytes(chunk.try_into().unwrap()))
        .collect()
}

/// A property that is a CFString, which CoreAudio hands over retained.
pub(crate) fn string(id: AudioObjectID, address: AudioObjectPropertyAddress) -> Option<String> {
    let value: CFStringRef = get::<usize>(id, address)? as CFStringRef;
    if value.is_null() {
        return None;
    }
    take_string(value)
}

/// The text of a retained CFString, which is released.
fn take_string(value: CFStringRef) -> Option<String> {
    // SAFETY: a valid CFString, released once below and not used after.
    unsafe {
        let length = CFStringGetLength(value);
        let room = CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;
        let mut buffer = vec![0u8; room.max(1) as usize];
        let copied = CFStringGetCString(
            value,
            buffer.as_mut_ptr().cast(),
            buffer.len() as isize,
            kCFStringEncodingUTF8,
        );
        CFRelease(value);
        if copied == 0 {
            return None;
        }
        let end = buffer.iter().position(|&b| b == 0).unwrap_or(buffer.len());
        buffer.truncate(end);
        String::from_utf8(buffer).ok()
    }
}
