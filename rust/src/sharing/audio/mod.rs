//! Capturing an application's sound: what the platforms share.
//!
//! Each platform supplies one thing, a thread that produces 16-bit stereo PCM
//! at 48 kHz: PulseAudio monitors on Linux, WASAPI loopback on Windows,
//! ScreenCaptureKit on the Mac. Publishing the track and feeding LiveKit is
//! the same on all of them and lives here, so it exists once — for the audio
//! that rides along with a screen share, and for a sound share, which is only
//! this.
use crate::api::screenshare::types::{AudioSource, ScreenShareConfig, ShareSource};
use crate::api::soundshare::SoundShareConfig;
use catch_up::CatchUp;
use livekit::options::{audio, TrackPublishOptions};
use livekit::prelude::*;
use livekit::track::{LocalAudioTrack, LocalTrack, TrackSource};
use livekit::webrtc::audio_frame::AudioFrame;
use livekit::webrtc::audio_source::native::NativeAudioSource;
use livekit::webrtc::audio_source::{AudioSourceOptions, RtcAudioSource};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};
use tokio::sync::mpsc::Sender as FrameSender;
use tokio::task::JoinHandle as TaskHandle;

mod catch_up;
#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
mod linux_all;
#[cfg(target_os = "linux")]
mod linux_app;
#[cfg(test)]
mod live_test;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(any(target_os = "macos", test))]
mod macos_block;
#[cfg(any(target_os = "linux", test))]
mod mixer;
#[cfg(target_os = "linux")]
mod pulse;
#[cfg(target_os = "windows")]
mod windows;

pub(crate) const SAMPLE_RATE: u32 = 48_000;
pub(crate) const NUM_CHANNELS: u32 = 2;
/// LiveKit's source buffers this much before it needs the next frame, which
/// also lets the platforms hand over frames of whatever length they get.
const QUEUE_MS: u32 = 100;
/// PCM frames in flight between the capture thread and the feed task.
const FRAMES_IN_FLIGHT: usize = 100;

pub(crate) enum Command {
    Terminate,
}

/// Interleaved samples, and when they were read from the device: how long they
/// then waited on the way to LiveKit is part of how late they are.
pub(crate) struct Pcm {
    samples: Vec<i16>,
    read_at: Instant,
}

impl Pcm {
    pub(crate) fn read_now(samples: Vec<i16>) -> Self {
        Self {
            samples,
            read_at: Instant::now(),
        }
    }

    fn length(&self) -> Duration {
        let per_channel = self.samples.len() as u64 / NUM_CHANNELS as u64;
        Duration::from_micros(per_channel * 1_000_000 / SAMPLE_RATE as u64)
    }
}

/// Which application's sound to capture, as each platform asks for it.
///
/// The two kinds of share choose it differently — a screen share takes the
/// audio belonging to the window it is capturing, a sound share is the choice
/// itself — so they both narrow down to this before any of the code below
/// cares which one it is serving.
// Each platform reads its own fields and ignores the others, so on any one of
// them some of these are dead by definition.
#[allow(dead_code)]
#[derive(Clone, Debug, Default)]
pub(crate) struct AudioSelection {
    /// Linux: the application picked, as the dialog listed it, which names
    /// the program whose streams to capture (`linux_app`); none means
    /// everything but Rift.
    pub app: Option<AudioSource>,
    /// Windows: the process whose audio to capture; none means everything but Rift.
    pub pid: Option<u32>,
    /// Mac: what Apple's picker chose for the share's capture, whose sound
    /// is captured (`macos.rs`); none when no pick was heard, and then there
    /// is no sound.
    #[cfg(target_os = "macos")]
    pub picked: Option<Arc<macos::PickedContent>>,
}

impl AudioSelection {
    /// Whether `other` captures the same sound, so a share switched to
    /// another source can keep the sound it has. A program is the same
    /// program whichever of its streams it was listed by.
    pub(crate) fn same_sound(&self, other: &AudioSelection) -> bool {
        // A Mac's sound is what the picker chose, and every pick is new.
        #[cfg(target_os = "macos")]
        return macos::same_pick(&self.picked, &other.picked);
        #[cfg(not(target_os = "macos"))]
        self.same_sound_where(other, cfg!(target_os = "windows"))
    }

    /// [`same_sound`](Self::same_sound), where `by_process` says whether the
    /// sound is captured by process (Windows). Linux is told the window's
    /// process too, and captures by program, so a switch to another window
    /// of no new program keeps its sound.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    fn same_sound_where(&self, other: &AudioSelection, by_process: bool) -> bool {
        let program = |app: &Option<AudioSource>| {
            app.as_ref()
                .map(|app| (app.binary.clone(), app.app_name.clone(), app.app_id.clone()))
        };
        (!by_process || self.pid == other.pid) && program(&self.app) == program(&other.app)
    }
}

// A screen share's selection is made once its capture has its picture, so on
// a Mac after the picker has answered: it takes that answer.

impl From<&ShareSource> for AudioSelection {
    fn from(source: &ShareSource) -> Self {
        Self {
            app: source.selected_audio_source.clone(),
            pid: source.selected_audio_source_pid,
            #[cfg(target_os = "macos")]
            picked: macos::newest_pick(),
        }
    }
}

impl From<&ScreenShareConfig> for AudioSelection {
    fn from(config: &ScreenShareConfig) -> Self {
        Self {
            app: config.selected_audio_source.clone(),
            pid: config.selected_audio_source_pid,
            #[cfg(target_os = "macos")]
            picked: macos::newest_pick(),
        }
    }
}

impl From<&SoundShareConfig> for AudioSelection {
    fn from(config: &SoundShareConfig) -> Self {
        Self {
            app: config.selected_audio_source.clone(),
            pid: config.selected_audio_source_pid,
            // A sound share has no picture to follow (not offered on a Mac).
            #[cfg(target_os = "macos")]
            picked: None,
        }
    }
}

/// Called before a screen share's capture opens, new or switched to. On a
/// Mac, where that capture's picker decides the sound, it starts listening to
/// the picker and forgets the last capture's pick; elsewhere it does nothing.
pub(crate) fn picking() {
    #[cfg(target_os = "macos")]
    macos::picking();
}

/// A platform's capture thread: reads audio until told to stop or until the
/// receiver goes away, and sends interleaved samples down `frames`. It says
/// through [`Opened`] once its capture is open.
pub(crate) type SpawnCapture =
    Box<dyn FnOnce(Receiver<Command>, FrameSender<Pcm>, Opened) -> JoinHandle<()> + Send>;

/// How a capture thread says its capture opened. One that returns without
/// saying so could not open it: its track is taken down again, and the share
/// says there is no sound, rather than ticking sound nobody hears.
pub(crate) struct Opened(mpsc::SyncSender<()>);

impl Opened {
    pub(crate) fn say(self) {
        let _ = self.0.send(());
    }
}

/// How long a capture thread is given to open its capture. Opening waits on
/// the sound server, which can take a connection and never answer.
const OPEN_WAIT: Duration = Duration::from_secs(5);

/// How long a stop waits for a capture thread, as `Capture::stop` waits for
/// the picture's: one stuck opening never reads its command, and the stop
/// holds the share, and Leave, until it has finished.
const STOP_WAIT: Duration = Duration::from_secs(2);

/// What a capture that stops on its own calls, on the feed task. The source
/// going away — the application closing, the stream ending — reaches us as the
/// capture thread finishing without having been asked to.
pub(crate) type OnEnded = Box<dyn Fn() + Send + 'static>;

/// A running audio capture: the platform thread plus the task feeding LiveKit.
pub(crate) struct AudioCaptureHandle {
    command_tx: Sender<Command>,
    capture_thread: JoinHandle<()>,
    feed_task: TaskHandle<()>,
    /// Set before the thread is asked to stop, so the feed task can tell a
    /// teardown from the source disappearing underneath it.
    stopping: Arc<AtomicBool>,
}

impl AudioCaptureHandle {
    pub(crate) fn terminate(self) {
        self.stopping.store(true, Ordering::SeqCst);
        let _ = self.command_tx.send(Command::Terminate);
        // Dropping the feed task drops its receiver, which also unblocks a
        // capture thread that is mid-send.
        self.feed_task.abort();
        join_within(self.capture_thread, STOP_WAIT);
    }
}

/// Join `thread` if it ends within `limit`, or leave it behind. It owns only
/// its own connection to the sound server and a sender nobody reads.
fn join_within(thread: JoinHandle<()>, limit: Duration) {
    let deadline = Instant::now() + limit;
    while !thread.is_finished() {
        if Instant::now() >= deadline {
            log::warn!(
                "audio: the capture thread did not stop in {} s; leaving it behind",
                limit.as_secs()
            );
            return;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    if thread.join().is_err() {
        log::warn!("audio: capture thread panicked");
    }
}

/// One request to capture an application's sound.
pub(crate) struct AudioCapture {
    pub selection: AudioSelection,

    /// What to call the published track. A sound share puts the application's
    /// name here — it is the only way everyone else's tile can say what is
    /// playing rather than just whose it is.
    pub track_name: String,

    /// Runs if the capture stops by itself — for a sound share, which *is* the
    /// capture, that is the share ending.
    pub on_ended: Option<OnEnded>,
}

/// Start capturing what [`request`] asks for and publish it into `room`.
/// `None` when nothing was selected or the platform could not open it; a
/// screen share carries on without its sound either way.
pub(crate) async fn start(room: &Room, request: AudioCapture) -> Option<AudioCaptureHandle> {
    #[cfg(target_os = "linux")]
    {
        linux::start(room, request).await
    }
    #[cfg(target_os = "windows")]
    {
        windows::start(room, request).await
    }
    #[cfg(target_os = "macos")]
    {
        macos::start(room, request).await
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (room, request);
        log::info!("audio: system audio capture is not available on this platform");
        None
    }
}

/// Applications currently playing. On Linux each is a PulseAudio sink input,
/// followed by the programs in `known` that are running but playing nothing
/// (`linux_app::quiet`); on Windows each is a process, with its id in `index`
/// (see [`windows::list_sources`]), and `known` is not needed: any process can
/// be picked by its id. A Mac lists nothing: its sound is what Apple's picker
/// chose (`macos.rs`).
pub(crate) fn list_sources(known: &[AudioSource]) -> Vec<AudioSource> {
    #[cfg(target_os = "linux")]
    {
        let mut listed = pulse::list_sink_inputs();
        let quiet = linux_app::quiet(&listed, known, linux_app::program_runs);
        listed.extend(quiet);
        listed
    }
    #[cfg(target_os = "windows")]
    {
        let _ = known;
        windows::list_sources()
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows")))]
    {
        let _ = known;
        Vec::new()
    }
}

/// Publish a screen-share audio track and start the thread that fills it.
///
/// The source is `ScreenshareAudio` for a sound share too: LiveKit has no
/// source for "an application's sound", and this is the one every client
/// already treats as audio that is not somebody's microphone — including the
/// server, which leaves it alone when it takes a muted member's mic away.
pub(crate) async fn publish_and_feed(
    room: &Room,
    spawn: SpawnCapture,
    track_name: &str,
    on_ended: Option<OnEnded>,
) -> Option<AudioCaptureHandle> {
    let source = NativeAudioSource::new(
        AudioSourceOptions::default(),
        SAMPLE_RATE,
        NUM_CHANNELS,
        QUEUE_MS,
    );
    let track =
        LocalAudioTrack::create_audio_track(track_name, RtcAudioSource::Native(source.clone()));
    let publication = match room
        .local_participant()
        .publish_track(
            LocalTrack::Audio(track),
            TrackPublishOptions {
                source: TrackSource::ScreenshareAudio,
                // The default is a mono rate; two channels need twice it.
                audio_encoding: Some(audio::MUSIC_HIGH_QUALITY_STEREO.encoding),
                // On by default, and made for a voice: Opus takes quiet sound
                // for silence, stops sending it and has the far end play
                // a flat hiss instead. A game's quiet ambience or the tail of
                // a note is not silence, and came through chopped (Nov 14).
                // RED is off already: the SDK leaves it out of an encrypted
                // call, as every call is.
                dtx: false,
                ..Default::default()
            },
        )
        .await
    {
        Ok(publication) => publication,
        Err(e) => {
            log::warn!("audio: could not publish the track: {e:?}");
            return None;
        }
    };
    log::info!("audio: track published");

    let (command_tx, command_rx) = mpsc::channel();
    let (frame_tx, mut frame_rx) = tokio::sync::mpsc::channel::<Pcm>(FRAMES_IN_FLIGHT);
    let (opened_tx, opened_rx) = mpsc::sync_channel(1);
    let capture_thread = spawn(command_rx, frame_tx, Opened(opened_tx));
    // Before the feed starts, so a capture that never opened is no source
    // that went away (`on_ended`): it is this start failing.
    let opened = tokio::task::spawn_blocking(move || opened_rx.recv_timeout(OPEN_WAIT).is_ok())
        .await
        .unwrap_or(false);
    if !opened {
        log::warn!("audio: the capture did not open; taking its track down");
        let participant = room.local_participant();
        if let Err(e) = participant.unpublish_track(&publication.sid()).await {
            log::warn!("audio: unpublishing the track: {e:?}");
        }
        let _ = command_tx.send(Command::Terminate);
        drop(frame_rx);
        let _ = tokio::task::spawn_blocking(move || join_within(capture_thread, STOP_WAIT)).await;
        return None;
    }
    let stopping = Arc::new(AtomicBool::new(false));
    let ended_flag = Arc::clone(&stopping);
    let feed_task = tokio::spawn(async move {
        let mut catch_up = CatchUp::default();
        let mut dropped = Duration::ZERO;
        while let Some(pcm) = frame_rx.recv().await {
            if !catch_up.admit(pcm.read_at, pcm.length(), Instant::now()) {
                dropped += pcm.length();
                continue;
            }
            if !dropped.is_zero() {
                log::info!("audio: dropped {} ms to keep up", dropped.as_millis());
                dropped = Duration::ZERO;
            }
            let samples = pcm.samples;
            let frame = AudioFrame {
                samples_per_channel: samples.len() as u32 / NUM_CHANNELS,
                data: samples.as_slice().into(),
                sample_rate: SAMPLE_RATE,
                num_channels: NUM_CHANNELS,
            };
            if let Err(e) = source.capture_frame(&frame).await {
                log::warn!("audio: LiveKit refused a frame: {e}");
            }
        }
        // The channel closed, so the capture thread is gone. If nobody asked
        // it to stop, the source went away — the application quit, or the
        // stream it was playing ended.
        if !ended_flag.load(Ordering::SeqCst) {
            log::info!("audio: the captured source stopped");
            if let Some(on_ended) = on_ended {
                on_ended();
            }
        }
    });
    Some(AudioCaptureHandle {
        command_tx,
        capture_thread,
        feed_task,
        stopping,
    })
}

/// Interleaved little-endian 16-bit PCM bytes as samples. A trailing odd
/// byte, which a device should never produce, is dropped.
pub(crate) fn samples_from_le_bytes(bytes: &[u8]) -> Vec<i16> {
    bytes
        .chunks_exact(2)
        .map(|pair| i16::from_le_bytes([pair[0], pair[1]]))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn app(binary: &str, index: u32) -> AudioSource {
        AudioSource {
            index,
            sink: 1,
            app_name: binary.to_string(),
            binary: binary.to_string(),
            media_name: String::new(),
            app_id: String::new(),
            pid: Some(7),
            playing: true,
        }
    }

    #[test]
    fn a_stop_leaves_a_capture_thread_that_does_not_end() {
        let stuck = std::thread::spawn(|| std::thread::sleep(Duration::from_secs(10)));
        let started = Instant::now();
        join_within(stuck, Duration::from_millis(100));
        assert!(started.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn a_stop_joins_a_capture_thread_that_ends() {
        let ending = std::thread::spawn(|| std::thread::sleep(Duration::from_millis(20)));
        let started = Instant::now();
        join_within(ending, Duration::from_secs(5));
        assert!(started.elapsed() < Duration::from_secs(1));
    }

    fn pid(pid: u32) -> AudioSelection {
        AudioSelection {
            pid: Some(pid),
            ..AudioSelection::default()
        }
    }

    fn of(app: AudioSource) -> AudioSelection {
        AudioSelection {
            app: Some(app),
            ..AudioSelection::default()
        }
    }

    #[test]
    fn the_same_process_is_the_same_sound_where_sound_is_by_process() {
        assert!(pid(1).same_sound_where(&pid(1), true));
        assert!(!pid(1).same_sound_where(&pid(2), true));
        assert!(!pid(1).same_sound_where(&AudioSelection::default(), true));
    }

    #[test]
    fn a_window_s_process_is_no_other_sound_where_sound_is_by_program() {
        // Linux names the window's process too, and captures by program.
        let firefox = |pid| AudioSelection {
            pid: Some(pid),
            ..of(app("firefox", 3))
        };
        assert!(firefox(1).same_sound_where(&firefox(2), false));
        assert!(!firefox(1).same_sound_where(&firefox(2), true));
        assert!(!firefox(1).same_sound_where(&of(app("mpv", 3)), false));
    }

    #[test]
    fn the_same_program_is_the_same_sound_whatever_stream_it_was_listed_by() {
        // A sink-input's index changes with each stream the program opens.
        // Asked as Linux captures, by program: a Mac's sound is the pick's.
        let same = |a: &AudioSelection, b: &AudioSelection| a.same_sound_where(b, false);
        assert!(same(&of(app("firefox", 3)), &of(app("firefox", 9))));
        assert!(!same(&of(app("firefox", 3)), &of(app("mpv", 3))));
        assert!(!same(&of(app("firefox", 3)), &AudioSelection::default()));
    }

    #[test]
    fn everything_but_rift_is_the_same_as_itself() {
        assert!(AudioSelection::default().same_sound(&AudioSelection::default()));
    }

    #[test]
    fn bytes_become_little_endian_samples() {
        assert_eq!(
            samples_from_le_bytes(&[0x01, 0x00, 0xFF, 0xFF, 0x00, 0x80]),
            [1, -1, i16::MIN]
        );
    }

    #[test]
    fn an_odd_trailing_byte_is_dropped() {
        assert_eq!(samples_from_le_bytes(&[0x01, 0x00, 0x02]), [1]);
    }
}
