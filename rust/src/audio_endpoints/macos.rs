//! The Mac's devices under the ids WebRTC's Mac audio module gives them: the
//! device's UID, named as WebRTC names it, in its order (`coreaudio`). The
//! system converts any format, so every device opens.

use crate::api::audio_endpoints::AudioEndpoint;
use crate::coreaudio::{self, Device, Direction};

pub(crate) fn outputs() -> Vec<AudioEndpoint> {
    list(Direction::Output)
}

pub(crate) fn inputs() -> Vec<AudioEndpoint> {
    list(Direction::Input)
}

fn list(direction: Direction) -> Vec<AudioEndpoint> {
    coreaudio::list(direction)
        .into_iter()
        .map(endpoint)
        .collect()
}

fn endpoint(device: Device) -> AudioEndpoint {
    AudioEndpoint {
        device_id: device.uid,
        name: device.name,
        channels: device.channels,
        sample_rate: device.sample_rate,
        opens: true,
    }
}
