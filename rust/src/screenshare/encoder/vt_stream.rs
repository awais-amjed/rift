//! The pure half of the Mac's VideoToolbox encoder (`videotoolbox.rs`): what
//! it is opened with, and its pictures turned into what the track takes.
//!
//! VideoToolbox hands back each picture as AVCC (H264) or HVCC (H265): NAL
//! units each behind a big-endian length, and the parameter sets kept apart
//! in the format description. WebRTC's packetizer splits a payload at start
//! codes, and a viewer starts only from a keyframe that carries its parameter
//! sets, so each picture goes out in Annex B with four-byte start codes (what
//! encryption needs, `h264::with_long_start_codes`), the sets in front of every
//! keyframe. Kept apart from the session so it is tested on every system.
use super::{EncoderSettings, GpuCodec};
use crate::api::screenshare::types::VideoCodec;

/// Whether a Mac share runs on Rift's own ScreenCaptureKit stream
/// (`capture_sck.rs`): GPU capture on, in a codec the Mac's hardware encoder
/// makes (`encodes`). Elsewhere libwebrtc's capturer, with its own picker,
/// takes it: VP8 and VP9 are libwebrtc's to encode, from the pictures it
/// captures itself.
pub(crate) fn takes_rifts_stream(
    gpu_capture: bool,
    codec: VideoCodec,
    encodes: impl Fn(GpuCodec) -> bool,
) -> bool {
    gpu_capture && GpuCodec::for_share(codec).is_some_and(encodes)
}

/// The profile the session encodes in (`RIFT_VT_*` in `mac_share.h`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub(crate) enum Profile {
    H264Baseline = 0,
    H264High = 1,
    HevcMain = 2,
}

/// What the session is opened with (`RiftVtConfig` in `mac_share.h`).
#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(C)]
pub(crate) struct VtConfig {
    pub profile: i32,
    pub width: i32,
    pub height: i32,
    pub fps: i32,
    pub key_interval: i32,
    pub key_interval_seconds: f64,
    pub average_bps: i64,
    pub limit_bytes: i64,
    pub limit_seconds: f64,
    pub low_latency: i32,
}

/// The stretch VideoToolbox's cap (`DataRateLimits`) is counted over.
pub(crate) const LIMIT_SECONDS: f64 = 1.0;

/// The cap for an average of `average_bps`: as many bytes in a second as the
/// average and the rate gate's allowance ahead of it
/// (`rate_gate::encoder_buffer_bits`), which NVENC and AMF are given as their
/// buffer. Above it VideoToolbox makes the picture coarser rather than late; a
/// keyframe a viewer asked for is still let through, and the gate leaves out
/// the pictures after it.
pub(crate) fn rate_limit(average_bps: u32, buffer_bits: u32) -> (i64, f64) {
    let bits = u64::from(average_bps) + u64::from(buffer_bits);
    ((bits / 8) as i64, LIMIT_SECONDS)
}

/// What a share's session is opened with: its codec and size, at `fps`, a
/// keyframe at least every `gop_seconds`, starting at `start_bps` with the
/// gate's `buffer_bits` of allowance.
pub(crate) fn vt_config(
    settings: &EncoderSettings,
    start_bps: u32,
    buffer_bits: u32,
    gop_seconds: u32,
) -> VtConfig {
    let profile = match (settings.codec, settings.h264_high) {
        (GpuCodec::H265, _) => Profile::HevcMain,
        (GpuCodec::H264, true) => Profile::H264High,
        (GpuCodec::H264, false) => Profile::H264Baseline,
    };
    let fps = settings.fps.max(1);
    let (limit_bytes, limit_seconds) = rate_limit(start_bps, buffer_bits);
    VtConfig {
        profile: profile as i32,
        width: settings.width as i32,
        height: settings.height as i32,
        fps: fps as i32,
        key_interval: fps.saturating_mul(gop_seconds) as i32,
        key_interval_seconds: f64::from(gop_seconds),
        average_bps: i64::from(start_bps),
        limit_bytes,
        limit_seconds,
        // Asked of both codecs; the session opens again without it where
        // VideoToolbox will not.
        low_latency: 1,
    }
}

/// An encoded picture as VideoToolbox gave it: length-prefixed NAL units, each
/// length `length_size` bytes, turned into Annex B with four-byte start codes,
/// and `sets` (bare parameter sets, given with a keyframe) in front.
pub(crate) fn annex_b(
    sample: &[u8],
    length_size: usize,
    sets: &[&[u8]],
) -> Result<Vec<u8>, String> {
    if !(1..=4).contains(&length_size) {
        return Err(format!("a NAL length of {length_size} bytes"));
    }
    const START: [u8; 4] = [0, 0, 0, 1];
    let mut whole = Vec::with_capacity(
        sample.len()
            + sets
                .iter()
                .map(|set| set.len() + START.len())
                .sum::<usize>()
            + 16,
    );
    for set in sets.iter().filter(|set| !set.is_empty()) {
        whole.extend_from_slice(&START);
        whole.extend_from_slice(set);
    }
    let mut at = 0;
    while at < sample.len() {
        let Some(prefix) = sample.get(at..at + length_size) else {
            return Err(format!(
                "{} bytes left over at the end of a picture",
                sample.len() - at
            ));
        };
        let len = prefix
            .iter()
            .fold(0usize, |len, &byte| len << 8 | usize::from(byte));
        at += length_size;
        let Some(unit) = sample.get(at..at + len) else {
            return Err(format!(
                "a NAL unit of {len} bytes in the {} left",
                sample.len() - at
            ));
        };
        // An empty unit says nothing, and a start code with nothing after it
        // would read as part of the next one's.
        if !unit.is_empty() {
            whole.extend_from_slice(&START);
            whole.extend_from_slice(unit);
        }
        at += len;
    }
    Ok(whole)
}

/// The timestamp to give VideoToolbox for a picture stamped `timestamp_us`,
/// after one given `last`: always later, as the session asks. The wall clock a
/// picture is stamped by can step back, and a repeat is stamped from the last.
pub(crate) fn later_than(last: Option<i64>, timestamp_us: i64) -> i64 {
    match last {
        Some(last) if timestamp_us <= last => last + 1,
        _ => timestamp_us,
    }
}

#[cfg(test)]
mod tests {
    use super::super::{h264, h265};
    use super::*;

    fn settings(codec: GpuCodec, high: bool) -> EncoderSettings {
        EncoderSettings {
            codec,
            width: 2560,
            height: 1440,
            fps: 120,
            max_bitrate_bps: 20_000_000,
            start_bitrate_bps: 1_000_000,
            h264_high: high,
            gpu_capture: true,
        }
    }

    /// One unit's bytes behind a 4-byte length.
    fn avcc(units: &[&[u8]]) -> Vec<u8> {
        let mut out = Vec::new();
        for unit in units {
            out.extend_from_slice(&(unit.len() as u32).to_be_bytes());
            out.extend_from_slice(unit);
        }
        out
    }

    const SPS: &[u8] = &[0x67, 0x64, 0x00, 0x28, 0xac];
    const PPS: &[u8] = &[0x68, 0xee, 0x3c, 0x80];
    // first_mb 0, slice type 2, PPS 0: readable once encrypted.
    const IDR: &[u8] = &[0x65, 0b1011_1000, 0x40, 0x12];
    const DELTA: &[u8] = &[0x41, 0x9a, 0x02, 0x00, 0x00, 0x01];

    #[test]
    fn each_unit_gets_a_four_byte_start_code() {
        let out = annex_b(&avcc(&[DELTA, DELTA]), 4, &[]).unwrap();
        assert_eq!(out, [&[0, 0, 0, 1], DELTA, &[0, 0, 0, 1], DELTA].concat());
    }

    #[test]
    fn a_keyframe_carries_its_parameter_sets_first() {
        let out = annex_b(&avcc(&[IDR]), 4, &[SPS, PPS]).unwrap();
        assert_eq!(
            out,
            [&[0, 0, 0, 1], SPS, &[0, 0, 0, 1], PPS, &[0, 0, 0, 1], IDR].concat()
        );
        assert!(h264::is_idr(&out));
        // Nothing for the sender's rewrites to do: long start codes, and a
        // PPS id a viewer can read through encryption.
        assert_eq!(h264::for_encryption(&out), None);
        // And the sets are taken as the ones to put in front of a later
        // keyframe sent bare.
        let mut sets = h264::ParameterSets::default();
        assert_eq!(sets.complete(out.clone()), out);
    }

    #[test]
    fn an_h265_keyframe_carries_all_three_sets() {
        const VPS: &[u8] = &[0x40, 0x01, 0x0c];
        const HSPS: &[u8] = &[0x42, 0x01, 0x01];
        const HPPS: &[u8] = &[0x44, 0x01, 0xc0];
        const HIDR: &[u8] = &[0x26, 0x01, 0xaf];
        let out = annex_b(&avcc(&[HIDR]), 4, &[VPS, HSPS, HPPS]).unwrap();
        assert!(h265::is_keyframe(&out));
        assert_eq!(h264::with_long_start_codes(&out), None);
        let mut sets = h265::ParameterSets::default();
        assert_eq!(sets.complete(out.clone()), out);
    }

    #[test]
    fn shorter_lengths_are_read_too() {
        let mut two = Vec::new();
        two.extend_from_slice(&(DELTA.len() as u16).to_be_bytes());
        two.extend_from_slice(DELTA);
        assert_eq!(
            annex_b(&two, 2, &[]).unwrap(),
            [&[0, 0, 0, 1], DELTA].concat()
        );
        let one = [&[DELTA.len() as u8][..], DELTA].concat();
        assert_eq!(
            annex_b(&one, 1, &[]).unwrap(),
            [&[0, 0, 0, 1], DELTA].concat()
        );
    }

    #[test]
    fn a_unit_running_past_the_end_is_refused() {
        let mut cut = avcc(&[DELTA]);
        cut.pop();
        assert!(annex_b(&cut, 4, &[]).is_err());
        assert!(annex_b(&[0, 0], 4, &[]).is_err());
    }

    #[test]
    fn a_length_size_videotoolbox_never_uses_is_refused() {
        assert!(annex_b(&avcc(&[DELTA]), 0, &[]).is_err());
        assert!(annex_b(&avcc(&[DELTA]), 5, &[]).is_err());
    }

    #[test]
    fn empty_units_and_sets_are_left_out() {
        let out = annex_b(&avcc(&[&[], DELTA]), 4, &[&[]]).unwrap();
        assert_eq!(out, [&[0, 0, 0, 1], DELTA].concat());
        assert_eq!(annex_b(&[], 4, &[]).unwrap(), Vec::<u8>::new());
    }

    #[test]
    fn the_profile_follows_the_codec_and_high() {
        let config = |codec, high| vt_config(&settings(codec, high), 1_000_000, 200_000, 60);
        assert_eq!(
            config(GpuCodec::H264, true).profile,
            Profile::H264High as i32
        );
        assert_eq!(
            config(GpuCodec::H264, false).profile,
            Profile::H264Baseline as i32
        );
        assert_eq!(
            config(GpuCodec::H265, true).profile,
            Profile::HevcMain as i32
        );
        assert_eq!(
            config(GpuCodec::H265, false).profile,
            Profile::HevcMain as i32
        );
    }

    #[test]
    fn the_session_is_opened_at_the_shares_size_rate_and_start() {
        let config = vt_config(&settings(GpuCodec::H264, true), 1_000_000, 200_000, 60);
        assert_eq!((config.width, config.height, config.fps), (2560, 1440, 120));
        // A keyframe a minute at most, unasked: the safety net the worker's
        // GOP is everywhere.
        assert_eq!(config.key_interval, 120 * 60);
        assert_eq!(config.key_interval_seconds, 60.0);
        assert_eq!(config.average_bps, 1_000_000);
        assert_eq!(config.low_latency, 1);
    }

    #[test]
    fn the_cap_is_a_second_of_the_rate_and_the_gates_allowance() {
        // 4 Mbps and the gate's 0.2 s ahead: 4.8 Mbit, 600 KB, in a second.
        assert_eq!(rate_limit(4_000_000, 800_000), (600_000, 1.0));
        let config = vt_config(&settings(GpuCodec::H265, false), 4_000_000, 800_000, 60);
        assert_eq!((config.limit_bytes, config.limit_seconds), (600_000, 1.0));
    }

    #[test]
    fn a_rate_of_zero_frames_a_second_is_taken_as_one() {
        let mut zero = settings(GpuCodec::H264, true);
        zero.fps = 0;
        let config = vt_config(&zero, 1_000_000, 0, 60);
        assert_eq!((config.fps, config.key_interval), (1, 60));
    }

    #[test]
    fn only_a_codec_videotoolbox_makes_with_the_switch_on_takes_rifts_stream() {
        let both = |_: GpuCodec| true;
        assert!(takes_rifts_stream(true, VideoCodec::H264, both));
        assert!(takes_rifts_stream(true, VideoCodec::H265, both));
        assert!(!takes_rifts_stream(false, VideoCodec::H264, both));
        assert!(!takes_rifts_stream(true, VideoCodec::VP9, both));
        assert!(!takes_rifts_stream(true, VideoCodec::VP8, both));
        let h264_only = |codec: GpuCodec| codec == GpuCodec::H264;
        assert!(!takes_rifts_stream(true, VideoCodec::H265, h264_only));
    }

    #[test]
    fn timestamps_only_go_forward() {
        assert_eq!(later_than(None, 5), 5);
        assert_eq!(later_than(Some(5), 9), 9);
        assert_eq!(later_than(Some(9), 9), 10);
        assert_eq!(later_than(Some(9), 3), 10);
    }
}
