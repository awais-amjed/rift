//! A sound in WebM, read here rather than by the system: Opus in Matroska,
//! which is how a browser records a voice message (`VoiceNoteRecorder` on the
//! web; Chrome and Firefox make nothing else). The Mac's AVFoundation reads
//! no WebM, and a web voice message said "This sound's format doesn't play on
//! this computer" there (Dec 5 2026); Windows' Media Foundation takes the
//! same path as for Ogg (`sound_ogg`). This finds the Opus track and its
//! blocks, and `sound_ogg`'s libopus decodes them.
//!
//! Only what such a recording holds is read: an Opus track, its blocks
//! unlaced. A browser recording as it goes writes the segment and each
//! cluster with a size it does not know yet, so the reading walks the file
//! element by element instead of by the sizes of the ones it is inside; a
//! file cut short ends where its last whole block does.

use super::sound_ogg::{OpusHead, OpusSound, OPUS_RATE};
use super::Pcm;

// Matroska's element ids, their length bits in.
const SEGMENT: u32 = 0x1853_8067;
const TRACKS: u32 = 0x1654_AE6B;
const TRACK_ENTRY: u32 = 0xAE;
const TRACK_NUMBER: u32 = 0xD7;
const CODEC_ID: u32 = 0x86;
const CODEC_PRIVATE: u32 = 0x63A2;
const CLUSTER: u32 = 0x1F43_B675;
const SIMPLE_BLOCK: u32 = 0xA3;
const BLOCK_GROUP: u32 = 0xA0;
const BLOCK: u32 = 0xA1;
const DISCARD_PADDING: u32 = 0x75A2;

/// The elements read into; any other is stepped over whole.
const PARENTS: [u32; 5] = [SEGMENT, TRACKS, TRACK_ENTRY, CLUSTER, BLOCK_GROUP];

/// The most tracks read. A file of someone else's could say a track in two
/// bytes, each held in 40.
const MOST_TRACKS: usize = 64;

/// The shortest an Opus frame is, in microseconds: no more blocks are kept
/// than [decode]'s length could need at that.
const SHORTEST_FRAME_US: u64 = 2_500;

/// Whether [bytes] is a WebM (or any Matroska) file: its EBML header's id.
pub(super) fn is_webm(bytes: &[u8]) -> bool {
    bytes.starts_with(&[0x1A, 0x45, 0xDF, 0xA3])
}

/// [bytes]' Opus sound, at most [max_ms] of it.
pub(super) fn decode(bytes: &[u8], max_ms: u32) -> Result<Pcm, String> {
    let most_blocks = u64::from(max_ms) * 1_000 / SHORTEST_FRAME_US + 1;
    let file = read(bytes, usize::try_from(most_blocks).unwrap_or(usize::MAX))?;
    let track = file
        .tracks
        .iter()
        .find(|track| track.codec == b"A_OPUS")
        .ok_or("A WebM file with no Opus sound")?;
    let head = OpusHead::parse(track.private)?;
    let mut sound = OpusSound::new(&head, max_ms)?;
    // The last block's padding, in nanoseconds: its frames past the end.
    let mut padding = 0;
    for block in file.blocks.iter().filter(|b| b.track == track.number) {
        if sound.full() {
            padding = 0;
            break;
        }
        sound.decode(block.data)?;
        padding = block.discard_ns;
    }
    sound.trim_end(frames_in(padding));
    sound.finish()
}

/// A WebM file's tracks and blocks, as far as it could be read.
struct File<'a> {
    tracks: Vec<Track<'a>>,
    blocks: Vec<Block<'a>>,
}

#[derive(Default)]
struct Track<'a> {
    number: u64,
    codec: &'a [u8],
    /// For Opus, its `OpusHead`.
    private: &'a [u8],
}

/// A block group being read: where it ends, if it says, its block, and the
/// padding it says that block ends with.
type Group<'a> = (Option<usize>, Option<Block<'a>>, i64);

/// Adds the block of the group being read, if any, to [blocks].
fn close<'a>(group: &mut Option<Group<'a>>, blocks: &mut Vec<Block<'a>>) {
    if let Some((_, Some(mut block), discard_ns)) = group.take() {
        block.discard_ns = discard_ns;
        blocks.push(block);
    }
}

struct Block<'a> {
    track: u64,
    data: &'a [u8],
    /// How much of its end is past the sound, from its group.
    discard_ns: i64,
}

/// [bytes]' tracks and blocks, at most [most_blocks] of them.
fn read(bytes: &[u8], most_blocks: usize) -> Result<File<'_>, String> {
    let mut file = File {
        tracks: Vec::new(),
        blocks: Vec::new(),
    };
    // The block group being read: where it ends, if it says, and its parts.
    let mut group: Option<Group> = None;
    let mut at = 0;
    while at < bytes.len() && file.blocks.len() < most_blocks {
        let Some((id, size, start)) = element(bytes, at) else {
            break;
        };
        if matches!(id, BLOCK_GROUP | SIMPLE_BLOCK | CLUSTER) {
            close(&mut group, &mut file.blocks);
        }
        if PARENTS.contains(&id) {
            match id {
                TRACK_ENTRY => {
                    if file.tracks.len() >= MOST_TRACKS {
                        return Err("A WebM file with too many tracks".to_string());
                    }
                    file.tracks.push(Track::default());
                }
                BLOCK_GROUP => group = Some((size.map(|s| start.saturating_add(s)), None, 0)),
                _ => {}
            }
            at = start;
            continue;
        }
        let Some(size) = size else {
            return Err("A WebM file with an element of no size".to_string());
        };
        let Some(data) = start.checked_add(size).and_then(|end| bytes.get(start..end)) else {
            // Cut short: what came before it is the sound.
            break;
        };
        match id {
            TRACK_NUMBER => {
                if let Some(track) = file.tracks.last_mut() {
                    track.number = unsigned(data);
                }
            }
            CODEC_ID => {
                if let Some(track) = file.tracks.last_mut() {
                    track.codec = data;
                }
            }
            CODEC_PRIVATE => {
                if let Some(track) = file.tracks.last_mut() {
                    track.private = data;
                }
            }
            SIMPLE_BLOCK => file.blocks.push(block(data)?),
            BLOCK => {
                if let Some(group) = group.as_mut() {
                    group.1 = Some(block(data)?);
                }
            }
            DISCARD_PADDING => {
                if let Some(group) = group.as_mut() {
                    group.2 = signed(data);
                }
            }
            _ => {}
        }
        at = start + size;
        if group.as_ref().is_some_and(|g| g.0.is_some_and(|end| at >= end)) {
            close(&mut group, &mut file.blocks);
        }
    }
    close(&mut group, &mut file.blocks);
    Ok(file)
}

/// The element at [at]: its id, its size (none when the file does not say),
/// and where its contents start. None where no element can be read.
fn element(bytes: &[u8], at: usize) -> Option<(u32, Option<usize>, usize)> {
    let (id, id_len) = vint(bytes, at, 4)?;
    let (size, size_len) = vint(bytes, at + id_len, 8)?;
    // An id keeps its length bits.
    let id = (id | (1 << (7 * id_len))) as u32;
    // All ones is "not known".
    let unknown = size == (1 << (7 * size_len)) - 1;
    let size = if unknown {
        None
    } else {
        Some(usize::try_from(size).ok()?)
    };
    Some((id, size, at + id_len + size_len))
}

/// A variable-length number at [at] of at most [most] bytes, without its
/// length bits, and its length.
fn vint(bytes: &[u8], at: usize, most: usize) -> Option<(u64, usize)> {
    let first = *bytes.get(at)?;
    let len = first.leading_zeros() as usize + 1;
    if len > most {
        return None;
    }
    let rest = bytes.get(at + 1..at + len)?;
    let value = rest.iter().fold(u64::from(first) & (0xFF >> len), |value, &b| {
        (value << 8) | u64::from(b)
    });
    Some((value, len))
}

/// A block: its track and its frame. A browser never laces Opus, so a laced
/// block is refused rather than read wrong.
fn block(data: &[u8]) -> Result<Block<'_>, String> {
    let damaged = || "A damaged WebM block".to_string();
    let (track, len) = vint(data, 0, 8).ok_or_else(damaged)?;
    // Then the time (two bytes) and the flags.
    let flags = *data.get(len + 2).ok_or_else(damaged)?;
    if flags & 0x06 != 0 {
        return Err("A WebM file with laced blocks".to_string());
    }
    Ok(Block {
        track,
        data: &data[len + 3..],
        discard_ns: 0,
    })
}

fn unsigned(data: &[u8]) -> u64 {
    data.iter().take(8).fold(0, |value, &b| (value << 8) | u64::from(b))
}

fn signed(data: &[u8]) -> i64 {
    let bits = (data.len().min(8) * 8) as u32;
    if bits == 0 {
        return 0;
    }
    let value = unsigned(data) as i64;
    // Sign-extended from its own width.
    (value << (64 - bits)) >> (64 - bits)
}

/// [ns] of padding as Opus frames; none if it is not a length.
fn frames_in(ns: i64) -> usize {
    let ns = u64::try_from(ns).unwrap_or(0);
    (u128::from(ns) * u128::from(OPUS_RATE) / 1_000_000_000) as usize
}

#[cfg(test)]
mod tests {
    use super::*;

    // Rift's join sound (2.09 s, 44.1 kHz stereo) in WebM: by FFmpeg (libopus
    // at 48 kbps stereo, with its warm-up and last padding said), and by
    // Chrome's MediaRecorder from the sound played into it, the way the web
    // app records a voice message.
    const FFMPEG: &[u8] = include_bytes!("../../testdata/join_opus.webm");
    const CHROME: &[u8] = include_bytes!("../../testdata/join_chrome.webm");

    /// [bytes] with the size of the element [id] (at its last place) made
    /// "not known", as a browser writes it while still recording.
    fn with_unknown_size(bytes: &[u8], id: &[u8]) -> Vec<u8> {
        let at = bytes.windows(id.len()).rposition(|w| w == id).unwrap() + id.len();
        let (_, len) = vint(bytes, at, 8).unwrap();
        let mut out = bytes.to_vec();
        out[at] = 0xFF >> (len - 1);
        out[at + 1..at + len].fill(0xFF);
        out
    }

    #[test]
    fn knows_a_webm_file_by_its_first_bytes() {
        assert!(is_webm(FFMPEG) && is_webm(CHROME));
        assert!(!is_webm(include_bytes!("../../testdata/join_opus.ogg")));
    }

    #[test]
    fn decodes_as_many_frames_as_ffmpeg_does() {
        // Its warm-up dropped and its last block's padding: as the Ogg copy.
        let pcm = decode(FFMPEG, 30_000).unwrap();
        assert_eq!((pcm.channels, pcm.rate), (2, 48_000));
        assert_eq!(pcm.samples.len(), 100_311 * 2);
        assert!(pcm.samples.iter().any(|s| s.saturating_abs() > 3_000));
    }

    #[test]
    fn decodes_what_chrome_records() {
        let pcm = decode(CHROME, 30_000).unwrap();
        assert_eq!((pcm.channels, pcm.rate), (2, 48_000));
        // What FFmpeg decodes from it.
        assert_eq!(pcm.samples.len(), 97_920 * 2);
        assert!(pcm.samples.iter().any(|s| s.saturating_abs() > 3_000));
    }

    #[test]
    fn reads_a_recording_whose_sizes_are_not_known_yet() {
        let open = with_unknown_size(CHROME, &SEGMENT.to_be_bytes());
        let open = with_unknown_size(&open, &CLUSTER.to_be_bytes());
        assert_ne!(open, CHROME);
        assert_eq!(decode(&open, 30_000).unwrap().samples.len(), 97_920 * 2);
    }

    #[test]
    fn a_file_cut_short_plays_what_it_holds() {
        let pcm = decode(&CHROME[..CHROME.len() / 2], 30_000).unwrap();
        let frames = pcm.samples.len() / 2;
        assert!((20_000..97_920).contains(&frames), "{frames}");
    }

    #[test]
    fn stops_at_the_longest_asked_for() {
        assert_eq!(decode(FFMPEG, 500).unwrap().ms(), 500);
    }

    #[test]
    fn refuses_what_it_cannot_read() {
        // The EBML header alone: no track.
        assert!(decode(&FFMPEG[..40], 30_000).is_err());
        assert!(decode(&[0x1A, 0x45, 0xDF, 0xA3], 30_000).is_err());
    }

    #[test]
    fn reads_numbers_and_sizes() {
        assert_eq!(vint(&[0x81], 0, 8), Some((1, 1)));
        assert_eq!(vint(&[0x40, 0x02], 0, 8), Some((2, 2)));
        assert_eq!(vint(&[0x00], 0, 8), None);
        // The longest id is four bytes.
        assert_eq!(vint(&[0x08, 0, 0, 0, 1], 0, 4), None);
        assert_eq!(
            element(&[0x1F, 0x43, 0xB6, 0x75, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], 0),
            Some((CLUSTER, None, 12))
        );
        assert_eq!(signed(&[0xFF, 0x38]), -200);
        assert_eq!(signed(&[0x38, 0x44, 0x4C]), 3_687_500);
        assert_eq!(frames_in(3_687_500), 177);
        assert_eq!(frames_in(-5), 0);
    }

    #[test]
    fn refuses_a_laced_block() {
        // Track 1, time 0, Xiph lacing.
        assert!(block(&[0x81, 0, 0, 0x02, 1, 2]).is_err());
        let plain = block(&[0x81, 0, 0, 0x80, 9, 9]).unwrap();
        assert_eq!((plain.track, plain.data), (1, &[9, 9][..]));
    }

    #[test]
    fn holds_no_more_than_the_length_could_need() {
        // Track entries of two bytes each: refused past the most.
        let mut many = vec![0x1A, 0x45, 0xDF, 0xA3, 0x80];
        for _ in 0..=MOST_TRACKS {
            many.extend_from_slice(&[0xAE, 0x80]);
        }
        assert!(read(&many, 10).is_err());
        // Simple blocks of six bytes each: kept up to the most.
        let mut blocks = vec![0x1A, 0x45, 0xDF, 0xA3, 0x80];
        for _ in 0..1_000 {
            blocks.extend_from_slice(&[0xA3, 0x84, 0x81, 0, 0, 0x80]);
        }
        assert_eq!(read(&blocks, 100).unwrap().blocks.len(), 100);
    }
}

