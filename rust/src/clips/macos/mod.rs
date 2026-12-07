//! A chat video or sound played by AVFoundation, on the Mac (`av_player.m`,
//! built into this library by build.rs), on a thread of its own that takes
//! the app's requests and hands the runner each picture as it falls due, as
//! Windows' does.
//!
//! AVFoundation reads the file through a resource loader that answers from
//! the clip's [`Source`] (`av_loader.m`), so it never touches the disk, and
//! is told what kind of file it is from its first bytes
//! ([`super::content_type`]), having no name to go by. Its pictures come out
//! as IOSurface BGRA pixel buffers, AVFoundation having turned the file's
//! colour to RGB on the GPU, and go to the runner as they are
//! ([`PixelBuffer`]). Its sound plays on the output asked for, by the Core
//! Audio UID WebRTC lists it under.
//!
//! The poster and a soundboard clip's sound are read the same way
//! (`av_poster.m`, `av_sound.c`).
use super::content_type;
use super::emit;
use super::source::{ReadError, Source};
use super::Pcm;
use crate::api::clips::ClipEventKind;
use crate::coreaudio::Target;
use crate::watching::frames;
use crate::watching::pixel_buffer::PixelBuffer;
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{self, Receiver, Sender, TryRecvError};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use std::time::Duration;

/// How often a playing clip asks for a new picture: often enough for 120
/// frames a second. Paused, it only waits for a seek's picture.
const PLAYING_TICK: Duration = Duration::from_millis(4);
const PAUSED_TICK: Duration = Duration::from_millis(25);

/// [`AtomicU64`]'s "not known".
const UNKNOWN: u64 = u64::MAX;

/// Room for the player's words on a failure.
const WHY: usize = 256;

// ── The Objective-C side (av_clip.h) ──────────────────────────

#[repr(C)]
struct AvFile {
    file: *mut c_void,
    read: unsafe extern "C" fn(*mut c_void, u64, *mut u8, u64) -> i64,
    release: unsafe extern "C" fn(*mut c_void),
    length: u64,
    kind: *const c_char,
}

#[repr(C)]
#[derive(Default)]
struct AvState {
    ready: i32,
    ended: i32,
    failed: i32,
    seeking: i32,
    position: f64,
    duration: f64,
}

const CANNOT_DECODE: i32 = 1;

#[repr(C)]
struct AvClip {
    _opaque: [u8; 0],
}

unsafe extern "C" {
    fn rift_av_clip_open(
        file: AvFile,
        output: *const c_char,
        why: *mut c_char,
        why_size: usize,
    ) -> *mut AvClip;
    fn rift_av_clip_play(clip: *mut AvClip);
    fn rift_av_clip_pause(clip: *mut AvClip);
    fn rift_av_clip_seek(clip: *mut AvClip, position_ms: u64);
    fn rift_av_clip_set_volume(clip: *mut AvClip, volume: f32);
    fn rift_av_clip_state(
        clip: *mut AvClip,
        state: *mut AvState,
        why: *mut c_char,
        why_size: usize,
    );
    fn rift_av_clip_picture(clip: *mut AvClip) -> *mut c_void;
    fn rift_av_clip_close(clip: *mut AvClip);
    fn rift_av_poster(
        file: AvFile,
        longest: u32,
        jpeg: *mut *mut u8,
        jpeg_size: *mut usize,
        why: *mut c_char,
        why_size: usize,
    ) -> i32;
    fn rift_av_decode_sound(
        bytes: *const u8,
        size: usize,
        max_ms: u32,
        samples: *mut *mut i16,
        frames: *mut usize,
        channels: *mut u16,
        rate: *mut u32,
        why: *mut c_char,
        why_size: usize,
    ) -> i32;
    fn rift_av_free(memory: *mut c_void);
}

/// [file] for the Objective-C side, which holds a reference to it until it
/// calls [release_file]. [kind] must outlive the call it is handed to.
fn av_file(file: Arc<Source>, kind: &CStr) -> AvFile {
    let length = file.len();
    AvFile {
        file: Arc::into_raw(file) as *mut c_void,
        read: read_file,
        release: release_file,
        length,
        kind: kind.as_ptr(),
    }
}

/// av_clip.h's `read`: fills all [length] bytes unless the file ends first.
unsafe extern "C" fn read_file(file: *mut c_void, offset: u64, out: *mut u8, length: u64) -> i64 {
    // SAFETY: the pointer [av_file] made, alive until [release_file].
    let file = unsafe { &*(file as *const Source) };
    let mut done = 0usize;
    let wanted = length as usize;
    while done < wanted {
        match file.read_at(offset + done as u64, wanted - done) {
            Ok(span) if span.is_empty() => break,
            Ok(span) => {
                // SAFETY: [out] holds [length] bytes, and [done] + the span
                // stays within them.
                unsafe {
                    std::ptr::copy_nonoverlapping(
                        span.as_ref().as_ptr(),
                        out.add(done),
                        span.len(),
                    );
                }
                done += span.len();
            }
            Err(ReadError::Closed) => return -1,
            Err(ReadError::Failed(why)) => {
                log::warn!("Chat video read failed: {why}");
                return -2;
            }
        }
    }
    done as i64
}

/// av_clip.h's `release`: the Objective-C side's reference goes.
unsafe extern "C" fn release_file(file: *mut c_void) {
    // SAFETY: the pointer [av_file] made, released once.
    drop(unsafe { Arc::from_raw(file as *const Source) });
}

/// The output to hand AVFoundation: the chosen device while it is there, and
/// None (the default) when it is not, or none was chosen. Handed one that has
/// gone, a headset turned off, AVFoundation played nothing at all: every chat
/// video and sound failed with -11800, -12746 under it (Dec 4 2026), where the
/// cues and a watched share's sound fall back to the default.
fn present(output: Option<String>) -> Option<String> {
    match Target::chosen(output.as_deref()) {
        Some(Target::Device(_)) => output,
        Some(Target::Default) => None,
        None => {
            log::warn!(
                "Chat video: no output {}, playing on the default",
                output.unwrap_or_default()
            );
            None
        }
    }
}

/// The words the Objective-C side wrote into [why].
fn words(why: &[c_char]) -> String {
    // SAFETY: the buffer is 0-terminated, zeroed to start with.
    unsafe { CStr::from_ptr(why.as_ptr()) }
        .to_string_lossy()
        .into_owned()
}

/// What AVFoundation is told [file] is, from its first bytes; None for a
/// file it has no reader for.
fn kind_of(file: &Source) -> Result<Option<CString>, String> {
    let head = match file.read_at(0, content_type::HEAD) {
        Ok(span) => span.as_ref().to_vec(),
        Err(ReadError::Closed) => return Err("The video closed".to_string()),
        Err(ReadError::Failed(why)) => return Err(why),
    };
    Ok(content_type::of(&head).map(|kind| CString::new(kind).expect("no 0 in a type")))
}

// ── The clip ──────────────────────────────────────────────────

enum Command {
    Play,
    Pause,
    Seek(u64),
    Volume(f64),
}

pub(crate) struct Clip {
    /// Taken when it is dropped, which ends its thread.
    commands: Option<Sender<Command>>,
    time: Arc<Time>,
    thread: Option<JoinHandle<()>>,
}

/// Where the clip is, written by its thread at every tick.
struct Time {
    position_ms: AtomicU64,
    duration_ms: AtomicU64,
}

impl Clip {
    pub(crate) fn open(
        file: Arc<Source>,
        texture: u64,
        output: Option<String>,
    ) -> Result<Clip, String> {
        let (commands, inbox) = mpsc::channel();
        let time = Arc::new(Time {
            position_ms: AtomicU64::new(UNKNOWN),
            duration_ms: AtomicU64::new(UNKNOWN),
        });
        let (opened, open_result) = mpsc::sync_channel(1);
        let thread = {
            let time = time.clone();
            thread::Builder::new()
                .name("rift-clip".into())
                .spawn(move || run(file, texture, output, inbox, time, opened))
                .map_err(|e| format!("No thread for the video: {e}"))?
        };
        match open_result.recv() {
            Ok(Ok(())) => Ok(Clip {
                commands: Some(commands),
                time,
                thread: Some(thread),
            }),
            Ok(Err(e)) => {
                let _ = thread.join();
                Err(e)
            }
            Err(_) => {
                let _ = thread.join();
                Err("The video's thread stopped".to_string())
            }
        }
    }

    fn send(&self, command: Command) -> Result<(), String> {
        self.commands
            .as_ref()
            .and_then(|c| c.send(command).ok())
            .ok_or_else(|| "The video has stopped".to_string())
    }

    pub(crate) fn play(&self) -> Result<(), String> {
        self.send(Command::Play)
    }

    pub(crate) fn pause(&self) -> Result<(), String> {
        self.send(Command::Pause)
    }

    pub(crate) fn seek(&self, position_ms: u64) -> Result<(), String> {
        // Said at once, so a time read before the player lands is not the
        // old place.
        self.time.position_ms.store(position_ms, Ordering::SeqCst);
        self.send(Command::Seek(position_ms))
    }

    pub(crate) fn set_volume(&self, volume: f64) {
        let _ = self.send(Command::Volume(volume));
    }

    pub(crate) fn time(&self) -> (Option<u64>, Option<u64>) {
        let read = |a: &AtomicU64| Some(a.load(Ordering::SeqCst)).filter(|&v| v != UNKNOWN);
        (read(&self.time.position_ms), read(&self.time.duration_ms))
    }
}

impl Drop for Clip {
    fn drop(&mut self) {
        // Its thread ends when this goes; the player stops with it.
        self.commands = None;
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// The player, closed when it goes.
struct Player(*mut AvClip);

impl Drop for Player {
    fn drop(&mut self) {
        // SAFETY: opened, and closed only here.
        unsafe { rift_av_clip_close(self.0) };
    }
}

/// The clip's thread: opens the player, says whether that worked, then
/// serves requests and pictures until the clip is dropped.
fn run(
    file: Arc<Source>,
    texture: u64,
    output: Option<String>,
    inbox: Receiver<Command>,
    time: Arc<Time>,
    opened: mpsc::SyncSender<Result<(), String>>,
) {
    let kind = match kind_of(&file) {
        Ok(Some(kind)) => kind,
        Ok(None) => {
            // Opened, so the card hears why rather than a bare failure.
            let _ = opened.send(Ok(()));
            log::info!("Chat video: a format AVFoundation does not read");
            emit(
                texture,
                ClipEventKind::CannotDecode,
                0,
                0,
                "AVFoundation does not read this format".to_string(),
            );
            return;
        }
        Err(e) => {
            let _ = opened.send(Err(e));
            return;
        }
    };
    let output = present(output).and_then(|o| CString::new(o).ok());
    let mut why = [0 as c_char; WHY];
    // SAFETY: [kind], [output] and [why] outlive the call, which copies what
    // it keeps.
    let clip = unsafe {
        rift_av_clip_open(
            av_file(file, &kind),
            output.as_ref().map_or(std::ptr::null(), |o| o.as_ptr()),
            why.as_mut_ptr(),
            WHY,
        )
    };
    if clip.is_null() {
        let _ = opened.send(Err(words(&why)));
        return;
    }
    let player = Player(clip);
    let _ = opened.send(Ok(()));
    log::info!("Chat video: AVFoundation");

    let mut playing = false;
    let mut failed = false;
    let mut shown = (0u32, 0u32);
    loop {
        loop {
            let command = match inbox.try_recv() {
                Ok(command) => command,
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => return,
            };
            // SAFETY (each call below): plain calls on the open player.
            match command {
                Command::Play => {
                    unsafe { rift_av_clip_play(player.0) };
                    playing = true;
                }
                Command::Pause => {
                    unsafe { rift_av_clip_pause(player.0) };
                    playing = false;
                }
                Command::Seek(ms) => unsafe { rift_av_clip_seek(player.0, ms) },
                Command::Volume(volume) => unsafe {
                    rift_av_clip_set_volume(player.0, volume as f32)
                },
            }
        }
        let mut state = AvState::default();
        why[0] = 0;
        // SAFETY: the open player, and buffers of the sizes given.
        unsafe { rift_av_clip_state(player.0, &mut state, why.as_mut_ptr(), WHY) };
        if state.ended != 0 {
            playing = false;
            emit(texture, ClipEventKind::Ended, 0, 0, String::new());
        }
        if state.failed != 0 && !failed {
            failed = true;
            playing = false;
            let said = words(&why);
            log::warn!("Chat video failed: {said}");
            // The codes after " [" are for the log; the words are for the card.
            let reason = said.split(" [").next().unwrap_or_default().to_string();
            let kind = if state.failed == CANNOT_DECODE {
                ClipEventKind::CannotDecode
            } else {
                ClipEventKind::Failed
            };
            emit(texture, kind, 0, 0, reason);
        }
        if !failed {
            // SAFETY: the open player; the picture's reference is ours.
            if let Some(picture) = unsafe { PixelBuffer::adopt(rift_av_clip_picture(player.0)) } {
                let seen = picture.size();
                if frames::deliver(texture, picture) && seen != shown {
                    shown = seen;
                    emit(
                        texture,
                        ClipEventKind::PictureSize,
                        seen.0,
                        seen.1,
                        String::new(),
                    );
                }
            }
        }
        let ms = |s: f64| {
            if s.is_finite() && s >= 0.0 {
                (s * 1000.0) as u64
            } else {
                UNKNOWN
            }
        };
        // While a seek lands the player still says the old place: the one
        // `seek` stored stays until it has.
        if state.seeking == 0 {
            time.position_ms.store(ms(state.position), Ordering::SeqCst);
        }
        time.duration_ms.store(ms(state.duration), Ordering::SeqCst);
        thread::sleep(if playing { PLAYING_TICK } else { PAUSED_TICK });
    }
}

// ── The poster and a soundboard clip ──────────────────────────

/// [file]'s first picture, its longer side at most [longest], as a JPEG.
pub(crate) fn poster(file: Arc<Source>, longest: u32) -> Result<Vec<u8>, String> {
    let kind = kind_of(&file)?.ok_or("AVFoundation does not read this format")?;
    let mut jpeg: *mut u8 = std::ptr::null_mut();
    let mut size = 0usize;
    let mut why = [0 as c_char; WHY];
    // SAFETY: [kind] and the outs outlive the call.
    let made = unsafe {
        rift_av_poster(
            av_file(file, &kind),
            longest,
            &mut jpeg,
            &mut size,
            why.as_mut_ptr(),
            WHY,
        )
    };
    if made != 0 || jpeg.is_null() {
        return Err(words(&why));
    }
    // SAFETY: [size] bytes the call allocated, freed here once copied.
    let bytes = unsafe { std::slice::from_raw_parts(jpeg, size) }.to_vec();
    unsafe { rift_av_free(jpeg as *mut c_void) };
    Ok(bytes)
}

/// [bytes]' sound, at most [max_ms] of it, by Extended Audio File Services.
pub(crate) fn decode_sound(bytes: &[u8], max_ms: u32) -> Result<Pcm, String> {
    let mut samples: *mut i16 = std::ptr::null_mut();
    let mut frames = 0usize;
    let mut channels = 0u16;
    let mut rate = 0u32;
    let mut why = [0 as c_char; WHY];
    // SAFETY: [bytes] and the outs outlive the call.
    let decoded = unsafe {
        rift_av_decode_sound(
            bytes.as_ptr(),
            bytes.len(),
            max_ms,
            &mut samples,
            &mut frames,
            &mut channels,
            &mut rate,
            why.as_mut_ptr(),
            WHY,
        )
    };
    if decoded != 0 || samples.is_null() {
        return Err(words(&why));
    }
    // SAFETY: [frames] × [channels] samples the call allocated, freed here
    // once copied.
    let pcm = unsafe { std::slice::from_raw_parts(samples, frames * channels as usize) }.to_vec();
    unsafe { rift_av_free(samples as *mut c_void) };
    Ok(Pcm {
        samples: pcm,
        channels,
        rate,
    })
}
