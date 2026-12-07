//! A video from the chat, played from memory into one of the runner's
//! textures, the same kind a watched share is drawn into (`crate::watching`).
//!
//! An attachment is decrypted message content and never goes to disk, so the
//! player reads it from memory: from the app, a block at a time as it plays
//! ([`source`]), since a big one is fetched as it is watched. Each
//! platform's own player decodes it, with the system's decoders: Rift ships
//! none for a chat video (the owner's rule on H264, `CALLS.md`). On Linux
//! that is GStreamer ([`linux`]), on Windows the Media Engine ([`windows`]),
//! on the Mac AVFoundation ([`macos`], which plays a chat sound too);
//! elsewhere there is none yet ([`available`] false), and the card offers
//! the file to save.
//!
//! A clip is known by its texture: the app makes one per open clip and hands
//! it here, and every call after names it.
use crate::api::clips::{ClipEvent, ClipEventKind};
use crate::watching::frames;
use source::Source;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

// What AVFoundation is told a file is; pure, so tested anywhere.
#[cfg(any(target_os = "macos", test))]
mod content_type;
pub(crate) mod source;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
use linux::Clip;
#[cfg(target_os = "linux")]
mod poster_linux;
#[cfg(target_os = "linux")]
mod sound_linux;
#[cfg(any(target_os = "linux", windows, target_os = "macos"))]
mod sound_ogg;
#[cfg(any(target_os = "linux", windows, target_os = "macos"))]
mod sound_webm;

#[cfg(windows)]
mod media_engine;
#[cfg(windows)]
mod poster_windows;
#[cfg(windows)]
mod pulled_stream;
#[cfg(windows)]
mod sound_windows;
#[cfg(windows)]
mod windows;
#[cfg(windows)]
use windows::Clip;

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
use macos::Clip;

/// A sound decoded whole: 16-bit samples, interleaved.
pub(crate) struct Pcm {
    pub(crate) samples: Vec<i16>,
    pub(crate) channels: u16,
    pub(crate) rate: u32,
}

impl Pcm {
    /// How long it is, in milliseconds.
    pub(crate) fn ms(&self) -> u64 {
        let frames = self.samples.len() as u64 / u64::from(self.channels.max(1));
        frames * 1000 / u64::from(self.rate.max(1))
    }

    /// It as a WAV file: 16-bit PCM, which every system's player reads.
    pub(crate) fn wav(&self) -> Vec<u8> {
        // Decoders refuse a rate or length these would overflow at
        // (`sound_ogg::check_shape`, the length caps); saturating keeps a
        // header wrong rather than a debug build panicking.
        let data = u32::try_from(self.samples.len() * 2).unwrap_or(u32::MAX - 36);
        let block = self.channels * 2;
        let mut out = Vec::with_capacity(44 + data as usize);
        out.extend_from_slice(b"RIFF");
        out.extend_from_slice(&(36 + data).to_le_bytes());
        out.extend_from_slice(b"WAVEfmt ");
        out.extend_from_slice(&16u32.to_le_bytes());
        out.extend_from_slice(&1u16.to_le_bytes()); // PCM
        out.extend_from_slice(&self.channels.to_le_bytes());
        out.extend_from_slice(&self.rate.to_le_bytes());
        out.extend_from_slice(&self.rate.saturating_mul(u32::from(block)).to_le_bytes());
        out.extend_from_slice(&block.to_le_bytes());
        out.extend_from_slice(&16u16.to_le_bytes());
        out.extend_from_slice(b"data");
        out.extend_from_slice(&data.to_le_bytes());
        for sample in &self.samples {
            out.extend_from_slice(&sample.to_le_bytes());
        }
        out
    }
}

/// A chat sound in Ogg or WebM, [bytes], as a WAV file for the chat's player,
/// where the system reads neither (Windows and the Mac, `sound_ogg`,
/// `sound_webm`). Fails on one longer than [max_ms], which would take too
/// much memory decoded whole, and on anything not Ogg Vorbis or Opus, or
/// WebM Opus.
#[cfg(any(target_os = "linux", windows, target_os = "macos"))]
pub(crate) fn sound_as_wav(bytes: &[u8], max_ms: u32) -> Result<Vec<u8>, String> {
    // A second past the most, to tell one that is longer from one that ends
    // right there.
    let most = max_ms.saturating_add(1_000);
    let pcm = if sound_ogg::is_ogg(bytes) {
        sound_ogg::decode(bytes, most)?
    } else if sound_webm::is_webm(bytes) {
        sound_webm::decode(bytes, most)?
    } else {
        return Err("Neither an Ogg nor a WebM file".to_string());
    };
    if pcm.ms() > u64::from(max_ms) {
        return Err(format!("Longer than {} minutes", max_ms / 60_000));
    }
    Ok(pcm.wav())
}

/// [bytes]' sound, decoded by the system as a chat video's is (an Ogg or
/// WebM one here, `sound_ogg`, `sound_webm`), at most
/// [max_ms] of it: a soundboard clip, for the cue player to play on the
/// call's device. Fails where the system has no decoder for it.
pub(crate) fn decode_sound(bytes: Vec<u8>, max_ms: u32) -> Result<Pcm, String> {
    // Windows and the Mac have no Ogg reader (`sound_ogg`), and the Mac
    // none for WebM (`sound_webm`). Rift's WebM reader takes Opus alone, so
    // one it refuses still goes to GStreamer or Media Foundation, which
    // read Matroska with other codecs.
    if sound_ogg::is_ogg(&bytes) {
        return sound_ogg::decode(&bytes, max_ms);
    }
    if sound_webm::is_webm(&bytes) {
        let decoded = sound_webm::decode(&bytes, max_ms);
        #[cfg(target_os = "macos")]
        return decoded;
        #[cfg(not(target_os = "macos"))]
        match decoded {
            Ok(pcm) => return Ok(pcm),
            Err(e) => log::info!("soundboard: WebM left to the system ({e})"),
        }
    }
    #[cfg(target_os = "linux")]
    {
        sound_linux::decode(Source::memory(bytes), max_ms)
    }
    #[cfg(windows)]
    {
        sound_windows::decode(Source::memory(bytes), max_ms)
    }
    #[cfg(target_os = "macos")]
    {
        macos::decode_sound(&bytes, max_ms)
    }
}

/// Whether this computer plays a chat video here: on Windows, one without
/// Media Foundation (an N edition) does not.
pub(crate) fn available() -> bool {
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    {
        true
    }
    #[cfg(windows)]
    {
        media_engine::usable()
    }
}

static CLIPS: Mutex<Option<HashMap<u64, Clip>>> = Mutex::new(None);

fn with_clips<R>(f: impl FnOnce(&mut HashMap<u64, Clip>) -> R) -> R {
    let mut guard = CLIPS.lock().unwrap_or_else(|e| e.into_inner());
    f(guard.get_or_insert_with(HashMap::new))
}

/// Opens [source] into [texture], paused on its first picture, its sound
/// to play on [output] (the system's default when none). The app's answers
/// for [texture] go to [source] from now on.
pub(crate) fn open(
    source: Arc<Source>,
    texture: u64,
    mark: frames::MarkFn,
    output: Option<String>,
) -> Result<(), String> {
    close(texture);
    source::register(texture, source.clone());
    frames::open(texture, mark);
    match Clip::open(source, texture, output) {
        Ok(clip) => {
            with_clips(|clips| clips.insert(texture, clip));
            Ok(())
        }
        Err(e) => {
            source::unregister(texture);
            frames::close(texture);
            Err(e)
        }
    }
}

/// Runs [f] on [texture]'s clip; an error when there is none.
pub(crate) fn with<R>(texture: u64, f: impl FnOnce(&Clip) -> R) -> Result<R, String> {
    with_clips(|clips| clips.get(&texture).map(f))
        .ok_or_else(|| "That video is not open".to_string())
}

/// Stops [texture]'s clip and lets its bytes go. Once this returns its
/// texture is not marked again, so the runner may let it go.
pub(crate) fn close(texture: u64) {
    // Its reads woken first: stopping waits for the player's threads, which
    // may be waiting on the app for bytes, or delivering a picture. Then out
    // of the table, and dropped outside its lock.
    source::close(texture);
    let clip = with_clips(|clips| clips.remove(&texture));
    drop(clip);
    source::unregister(texture);
    frames::close(texture);
}

/// [source]'s first picture, its longer side at most [longest], as a JPEG:
/// what a video's card shows before it plays. The app's answers for [name]
/// go to [source] meanwhile, as a clip's do for its texture; a poster reads
/// only as far as the file's index and first picture.
pub(crate) fn poster(source: Arc<Source>, name: u64, longest: u32) -> Result<Vec<u8>, String> {
    source::register(name, source.clone());
    #[cfg(target_os = "linux")]
    let made = poster_linux::poster(source, longest);
    #[cfg(windows)]
    let made = poster_windows::poster(source, longest);
    #[cfg(target_os = "macos")]
    let made = macos::poster(source, longest);
    source::unregister(name);
    made
}

/// What a player tells the app about [texture]'s clip.
fn emit(texture: u64, kind: ClipEventKind, width: u32, height: u32, reason: String) {
    crate::api::clips::emit_clip_event(ClipEvent {
        texture,
        kind,
        width,
        height,
        reason,
    });
}
