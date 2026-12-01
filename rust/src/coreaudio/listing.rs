//! Which devices WebRTC's Mac audio module lists, and what a chosen id means,
//! as plain decisions on what CoreAudio reported. `devices` asks CoreAudio and
//! hands the answers here.
//!
//! WebRTC's rules (`mac_audio_utils::IsInputDevice` / `IsOutputDevice` in
//! libwebrtc's `audio_device_utils_mac.cc`, which the AudioEngine module
//! flutter_webrtc runs on the Mac lists by): an aggregate, virtual or unknown
//! transport is never listed; otherwise a device is an input if it has an
//! input stream of a known terminal type, or only input streams of unknown
//! type and no output stream, and the same the other way round for an output.

/// Whether a device is read from or played to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Direction {
    Input,
    Output,
}

/// The id WebRTC gives its own first entry, which plays or records on the
/// system default and follows it (`RTCIODevice`'s `kDefaultDeviceId`).
pub(crate) const DEFAULT_ID: &str = "default";

/// `kAudioDeviceTransportTypeUnknown`, `…Aggregate` (`'grup'`) and `…Virtual`
/// (`'virt'`).
const UNLISTED_TRANSPORTS: [u32; 3] = [
    0,
    u32::from_be_bytes(*b"grup"),
    u32::from_be_bytes(*b"virt"),
];

/// `kAudioStreamTerminalTypeUnknown`.
const UNKNOWN_TERMINAL: u32 = 0;

/// One of a device's streams, as CoreAudio describes it: its direction (0
/// output, 1 input) and terminal type, each None where it would not say.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Stream {
    pub direction: Option<u32>,
    pub terminal: Option<u32>,
}

/// Whether WebRTC lists a device with `transport` and `streams` for
/// `direction`.
pub(crate) fn listed(direction: Direction, transport: Option<u32>, streams: &[Stream]) -> bool {
    if transport.is_some_and(|transport| UNLISTED_TRANSPORTS.contains(&transport)) {
        return false;
    }
    let (wanted, other) = match direction {
        Direction::Input => (1, 0),
        Direction::Output => (0, 1),
    };
    let mut valid = 0;
    let mut unknown = 0;
    let mut others = 0;
    for stream in streams {
        match stream.direction {
            Some(d) if d == wanted => match stream.terminal {
                Some(UNKNOWN_TERMINAL) => unknown += 1,
                _ => valid += 1,
            },
            Some(d) if d == other => others += 1,
            _ => {}
        }
    }
    valid > 0 || (unknown > 0 && others == 0)
}

/// Whether a chosen id means the system default: none at all, or WebRTC's
/// own default entry.
pub(crate) fn means_default(device_id: Option<&str>) -> bool {
    device_id.is_none_or(|id| id == DEFAULT_ID)
}

#[cfg(test)]
mod tests {
    use super::*;

    const BUILT_IN: Option<u32> = Some(u32::from_be_bytes(*b"bltn"));
    const USB: Option<u32> = Some(u32::from_be_bytes(*b"usb "));

    fn stream(direction: u32, terminal: u32) -> Stream {
        Stream {
            direction: Some(direction),
            terminal: Some(terminal),
        }
    }

    #[test]
    fn a_headset_is_both() {
        let headset = [stream(0, 0x100), stream(1, 0x201)];
        assert!(listed(Direction::Input, USB, &headset));
        assert!(listed(Direction::Output, USB, &headset));
    }

    #[test]
    fn speakers_are_only_an_output() {
        let speakers = [stream(0, 0x301)];
        assert!(listed(Direction::Output, BUILT_IN, &speakers));
        assert!(!listed(Direction::Input, BUILT_IN, &speakers));
    }

    #[test]
    fn aggregate_virtual_and_unknown_transports_are_never_listed() {
        let both = [stream(0, 0x100), stream(1, 0x201)];
        for transport in [b"grup", b"virt"] {
            let transport = Some(u32::from_be_bytes(*transport));
            assert!(!listed(Direction::Input, transport, &both));
            assert!(!listed(Direction::Output, transport, &both));
        }
        assert!(!listed(Direction::Output, Some(0), &both));
        // A transport CoreAudio would not tell is judged by its streams.
        assert!(listed(Direction::Output, None, &both));
    }

    #[test]
    fn unknown_terminals_count_only_with_nothing_the_other_way() {
        let only_unknown_input = [stream(1, 0)];
        assert!(listed(Direction::Input, USB, &only_unknown_input));
        let unknown_input_and_output = [stream(1, 0), stream(0, 0x100)];
        assert!(!listed(Direction::Input, USB, &unknown_input_and_output));
        assert!(listed(Direction::Output, USB, &unknown_input_and_output));
    }

    #[test]
    fn a_stream_with_no_terminal_type_counts() {
        let input = [Stream {
            direction: Some(1),
            terminal: None,
        }];
        assert!(listed(Direction::Input, USB, &input));
        let no_direction = [Stream {
            direction: None,
            terminal: Some(0x100),
        }];
        assert!(!listed(Direction::Output, USB, &no_direction));
    }

    #[test]
    fn nothing_and_the_default_entry_mean_the_default() {
        assert!(means_default(None));
        assert!(means_default(Some("default")));
        assert!(!means_default(Some("BuiltInSpeakerDevice")));
        assert!(!means_default(Some("")));
    }
}
