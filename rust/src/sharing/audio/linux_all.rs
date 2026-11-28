//! Linux: every application's sound but Rift's, the way a whole-screen share
//! takes it on Windows — or every stream of one application ([`App`]).
//!
//! PulseAudio has no "everything but this process". A sink's monitor carries
//! what the sink plays, Rift's call included, and a call that hears itself
//! echoes. So each application's stream is recorded on its own, through a
//! monitor narrowed to it, as a single-application share does, and the
//! streams are mixed here. Applications that start playing after the share
//! began join it, and ones that stop leave it.
//!
//! Nothing here waits on the server. The streams already followed are read
//! on every turn, and a stall while a new one is looked up and opened was a
//! click in all the others — heard Oct 14 2026 as a 20 ms dip when a second
//! app started.
use super::linux::connect_stream;
use super::linux_app::App;
use super::mixer::Mixer;
use super::pulse;
use super::{samples_from_le_bytes, Command, Opened, Pcm};
use crate::api::screenshare::types::AudioSource;
use crate::pulse::Connection;
use libpulse_binding as pa;
use pa::callbacks::ListResult;
use pa::context::subscribe::{Facility, InterestMaskSet};
use pa::stream::{PeekResult, State, Stream};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, TryRecvError};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use tokio::sync::mpsc::Sender as FrameSender;

/// How often the streams playing may be listed again. A volume slider being
/// dragged changes its stream many times a second, and each change only
/// needs to be looked at once.
const RELIST_EVERY: Duration = Duration::from_millis(250);

/// How often a picked application is looked for: whether its process still
/// runs.
const CHECK_APP_EVERY: Duration = Duration::from_secs(1);

/// Whose streams a capture follows.
pub(super) enum Wanted {
    /// Everything but Rift's own.
    AllButRift,
    /// One application's, until it is gone.
    App(App),
}

/// One application's stream being recorded.
struct Followed {
    /// The sink it played to when it was opened. A stream moved to another
    /// device is opened again there, since its record stream does not move.
    sink: u32,
    stream: Stream,
}

pub(super) fn spawn_capture_thread(
    wanted: Wanted,
    commands: Receiver<Command>,
    frames: FrameSender<Pcm>,
    opened: Opened,
) -> JoinHandle<()> {
    thread::Builder::new()
        .name("share-audio".to_string())
        .spawn(move || run_capture(wanted, commands, frames, opened))
        .expect("no audio capture thread")
}

fn run_capture(
    wanted: Wanted,
    commands: Receiver<Command>,
    frames: FrameSender<Pcm>,
    opened: Opened,
) {
    let Some(mut connection) = Connection::open("rift-screenshare-audio") else {
        return;
    };
    opened.say();
    let changed = watch_sink_inputs(&mut connection);
    let rift = Rift::current();
    let mut followed: HashMap<u32, Followed> = HashMap::new();
    let mut mixer = Mixer::default();
    let mut listing: Option<Arc<Mutex<Listing>>> = None;
    let mut listed_at: Option<Instant> = None;
    // When the picked application last had a stream, and was last
    // looked for.
    let mut heard_at = Instant::now();
    let mut checked_at = Instant::now();
    match &wanted {
        Wanted::AllButRift => log::info!("audio: capturing everything but Rift"),
        Wanted::App(app) => log::info!("audio: capturing {}", app.describe()),
    }
    'capture: loop {
        match commands.try_recv() {
            Ok(Command::Terminate) | Err(TryRecvError::Disconnected) => break,
            Err(TryRecvError::Empty) => {}
        }
        if !connection.turn() {
            log::warn!("audio: PulseAudio mainloop failed");
            break;
        }
        // The loop turns on with a server that is gone, and nothing it
        // follows ever changes again: a share of a program still running
        // stayed up in silence, and a listing asked of the dead context
        // panicked the thread.
        if matches!(
            connection.context.get_state(),
            pa::context::State::Failed | pa::context::State::Terminated
        ) {
            log::warn!("audio: lost the PulseAudio server");
            break;
        }
        let due = listed_at.is_none_or(|at| at.elapsed() >= RELIST_EVERY);
        if listing.is_none() && due && changed.swap(false, Ordering::SeqCst) {
            listed_at = Some(Instant::now());
            listing = Some(Listing::ask(&mut connection));
        }
        let answer = listing.as_ref().and_then(|l| l.lock().unwrap().answer());
        if let Some(answer) = answer {
            listing = None;
            match answer {
                Some((playing, monitors)) => {
                    let playing = playing.into_iter().filter(|input| match &wanted {
                        Wanted::AllButRift => !rift.plays(input),
                        Wanted::App(app) => app.plays(input),
                    });
                    follow(
                        &mut connection,
                        &mut followed,
                        &mut mixer,
                        playing,
                        &monitors,
                    );
                }
                // Asked again on the next turn it may be.
                None => changed.store(true, Ordering::SeqCst),
            }
        }
        followed.retain(|&index, f| {
            let open = read(&mut f.stream, index, &mut mixer);
            if !open {
                log::info!("audio: stopped following sink-input #{index}");
                let _ = f.stream.disconnect();
                mixer.remove(index);
            }
            open
        });
        if let Wanted::App(app) = &wanted {
            if !followed.is_empty() {
                heard_at = Instant::now();
            }
            if checked_at.elapsed() >= CHECK_APP_EVERY {
                checked_at = Instant::now();
                // A sound share reports this upwards and ends; a screen
                // share carries on in silence.
                if app.ended(heard_at.elapsed()) {
                    log::info!("audio: the application is gone");
                    break;
                }
            }
        }
        while let Some(frame) = mixer.next_frame() {
            if frames.blocking_send(Pcm::read_now(frame)).is_err() {
                break 'capture;
            }
        }
    }
    for (_, mut f) in followed {
        let _ = f.stream.disconnect();
    }
    log::info!("audio: capture thread exiting");
}

/// Set whenever a stream starts, ends or changes, starting set so the first
/// turn lists what is already playing.
fn watch_sink_inputs(connection: &mut Connection) -> Arc<AtomicBool> {
    let changed = Arc::new(AtomicBool::new(true));
    let flag = Arc::clone(&changed);
    connection
        .context
        .set_subscribe_callback(Some(Box::new(move |facility, _, _| {
            if facility == Some(Facility::SinkInput) {
                flag.store(true, Ordering::SeqCst);
            }
        })));
    let _ = connection
        .context
        .subscribe(InterestMaskSet::SINK_INPUT, |_| {});
    changed
}

/// The streams playing and each sink's monitor, asked for together and
/// answered over later turns of the capture's own loop.
#[derive(Default)]
struct Listing {
    playing: Option<Vec<AudioSource>>,
    monitors: Option<HashMap<u32, String>>,
    failed: bool,
}

type Answer = Option<(Vec<AudioSource>, HashMap<u32, String>)>;

impl Listing {
    fn ask(connection: &mut Connection) -> Arc<Mutex<Listing>> {
        let listing = Arc::new(Mutex::new(Listing::default()));
        let introspect = connection.context.introspect();
        let (out, mut found) = (Arc::clone(&listing), Vec::new());
        let _ = introspect.get_sink_input_info_list(move |result| match result {
            ListResult::Item(info) => found.push(pulse::sink_input(info)),
            ListResult::End => out.lock().unwrap().playing = Some(std::mem::take(&mut found)),
            ListResult::Error => out.lock().unwrap().failed = true,
        });
        let (out, mut found) = (Arc::clone(&listing), HashMap::new());
        let _ = introspect.get_sink_info_list(move |result| match result {
            ListResult::Item(info) => {
                if let Some(monitor) = &info.monitor_source_name {
                    found.insert(info.index, monitor.to_string());
                }
            }
            ListResult::End => out.lock().unwrap().monitors = Some(std::mem::take(&mut found)),
            ListResult::Error => out.lock().unwrap().failed = true,
        });
        listing
    }

    /// Once both lists are in: them, or none if the server refused either.
    fn answer(&mut self) -> Option<Answer> {
        if self.failed {
            return Some(None);
        }
        if self.playing.is_none() || self.monitors.is_none() {
            return None;
        }
        Some(self.playing.take().zip(self.monitors.take()))
    }
}

/// Bring what is recorded in line with what is playing: open the streams
/// that are new, and close the ones that ended or moved to another device.
fn follow(
    connection: &mut Connection,
    followed: &mut HashMap<u32, Followed>,
    mixer: &mut Mixer,
    playing: impl Iterator<Item = AudioSource>,
    monitors: &HashMap<u32, String>,
) {
    let playing: HashMap<u32, u32> = playing.map(|input| (input.index, input.sink)).collect();
    followed.retain(|index, f| {
        let keep = playing.get(index) == Some(&f.sink);
        if !keep {
            let _ = f.stream.disconnect();
            mixer.remove(*index);
        }
        keep
    });
    for (&index, &sink) in &playing {
        if followed.contains_key(&index) {
            continue;
        }
        let Some(monitor) = monitors.get(&sink) else {
            continue;
        };
        if let Some(stream) = connect_stream(connection, index, monitor) {
            log::info!("audio: following sink-input #{index} on {monitor}");
            followed.insert(index, Followed { sink, stream });
        }
    }
}

/// Everything `stream` has waiting, into its lane. False once it can be read
/// no more; a stream still starting has nothing yet.
fn read(stream: &mut Stream, index: u32, mixer: &mut Mixer) -> bool {
    match stream.get_state() {
        State::Ready => {}
        State::Failed | State::Terminated => return false,
        _ => return true,
    }
    loop {
        match stream.peek() {
            Ok(PeekResult::Data(data)) => {
                mixer.push(index, &samples_from_le_bytes(data));
                let _ = stream.discard();
            }
            Ok(PeekResult::Hole(_)) => {
                let _ = stream.discard();
            }
            Ok(PeekResult::Empty) => return true,
            Err(e) => {
                log::warn!("audio: PulseAudio read failed: {e:?}");
                return false;
            }
        }
    }
}

/// How to tell Rift's own streams apart: this process, and any other copy of
/// Rift on the machine — a second profile is a call too.
struct Rift {
    pid: u32,
    binary: String,
}

impl Rift {
    fn current() -> Self {
        let binary = std::env::current_exe()
            .ok()
            .and_then(|path| path.file_name()?.to_str().map(str::to_lowercase))
            .unwrap_or_default();
        Self {
            pid: std::process::id(),
            binary,
        }
    }

    fn plays(&self, input: &AudioSource) -> bool {
        input.pid == Some(self.pid)
            || (!self.binary.is_empty() && input.binary.trim().to_lowercase() == self.binary)
    }
}
