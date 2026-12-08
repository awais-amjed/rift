//! The screenshare bridge: every function Dart can call, each exactly once.
//!
//! These exist on every platform because the bindings are generated once and
//! are not conditional. What sits behind them is `cfg(desktop)` (see
//! build.rs): capturing a desktop needs libwebrtc's `desktop_capturer`, which
//! exists only on Windows, Linux and macOS, so a phone gets the same API
//! answering "there is no desktop here" and shares its screen through the
//! Dart SDK instead.
pub mod types;

#[cfg(any(target_os = "windows", target_os = "linux"))]
use crate::screenshare::thumbnail;
#[cfg(desktop)]
use crate::screenshare::{session, sources};
#[cfg(desktop)]
use crate::sharing::audio;

use crate::frb_generated::StreamSink;
use std::sync::Mutex;
use types::{
    AudioSource, CaptureSource, ScreenShareConfig, ScreenshareEvent, ShareQuality, ShareRoom,
    ShareSource, VideoCodec, WindowApp,
};

// Set once when Flutter subscribes; replaced if it subscribes again.
static EVENT_SINK: Mutex<Option<StreamSink<ScreenshareEvent>>> = Mutex::new(None);

/// Subscribe to screenshare lifecycle events (e.g. the shared window closing).
/// Flutter listens to the returned stream for the app's lifetime.
pub fn screenshare_event_stream(sink: StreamSink<ScreenshareEvent>) {
    *EVENT_SINK.lock().unwrap() = Some(sink);
}

/// Emit an event to Flutter if a listener is attached. Safe from any thread.
pub(crate) fn emit_screenshare_event(event: ScreenshareEvent) {
    if let Some(sink) = EVENT_SINK.lock().unwrap().as_ref() {
        let _ = sink.add(event);
    }
}

/// Connect a second participant to the call's room and publish the chosen
/// screen or window (and, if asked, its audio) as screen-share tracks.
///
/// Only one share runs at a time; a second call while one is up is an error
/// rather than a replacement. Off the desktop it fails outright: the caller is
/// about to show a "sharing" state for a stream that would never arrive.
pub async fn start_screenshare(config: ScreenShareConfig) -> Result<String, String> {
    #[cfg(desktop)]
    {
        session::start(config).await
    }
    #[cfg(not(desktop))]
    {
        let _ = config;
        Err("Screen sharing from Rust is desktop-only on this build".to_string())
    }
}

/// Change a running share's frame rate, size, codec or sound without stopping
/// it, and return what is now in effect. The capture carries on, so a desktop
/// portal is not asked again; viewers see the picture blink while its track
/// is published again at the new size or in the new codec.
pub async fn update_screenshare(quality: ShareQuality) -> Result<ShareQuality, String> {
    #[cfg(desktop)]
    {
        session::update(quality).await
    }
    #[cfg(not(desktop))]
    {
        let _ = quality;
        Err("Screen sharing from Rust is desktop-only on this build".to_string())
    }
}

/// Say what the running share shows (#24): [about] is sealed already, by
/// Dart, under the channel's key; empty clears it. With no share running,
/// nothing happens.
pub async fn set_screenshare_about(about: String) -> Result<(), String> {
    #[cfg(desktop)]
    {
        session::set_about(about).await
    }
    #[cfg(not(desktop))]
    {
        let _ = about;
        Ok(())
    }
}

/// Take the running share into the room its call reconnected to, keeping the
/// capture: a region change or a rejoin leaves the share's own connection in
/// a room nobody is in any more. A desktop portal is not asked again; viewers
/// see the picture come back once it is published in the new room.
pub async fn move_screenshare(room: ShareRoom) -> Result<(), String> {
    #[cfg(desktop)]
    {
        session::move_to(room).await
    }
    #[cfg(not(desktop))]
    {
        let _ = room;
        Err("Screen sharing from Rust is desktop-only on this build".to_string())
    }
}

/// Switch the running share to another screen or window, keeping its
/// connection, so viewers keep watching. Returns whether its sound goes on.
///
/// On Linux a source that cannot be captured (a desktop picker cancelled)
/// leaves the share as it was; on Windows the old capture is already gone by
/// then, and the share ends (`ScreenshareEvent::SourceClosed`).
pub async fn switch_screenshare(source: ShareSource) -> Result<bool, String> {
    #[cfg(desktop)]
    {
        session::switch(source).await
    }
    #[cfg(not(desktop))]
    {
        let _ = source;
        Err("Screen sharing from Rust is desktop-only on this build".to_string())
    }
}

/// Stop the share and leave the room. Succeeds when nothing was running: a
/// teardown that errors would make every disconnect look like a failure.
pub async fn stop_screenshare() -> Result<String, String> {
    #[cfg(desktop)]
    {
        session::stop().await
    }
    #[cfg(not(desktop))]
    {
        Ok("No active session".to_string())
    }
}

/// Screens, or windows, in the order their indexes refer to. A share or a
/// thumbnail asked for by index means the source at that index in the list
/// most recently returned here.
pub fn list_capture_sources(capture_full_screen: bool) -> Vec<CaptureSource> {
    #[cfg(desktop)]
    {
        sources::list(capture_full_screen)
    }
    #[cfg(not(desktop))]
    {
        let _ = capture_full_screen;
        Vec::new()
    }
}

/// The app process [pid] runs, named by the program's own description and
/// with its icon. Windows only; elsewhere `None`, and the app is named from
/// what the desktop says.
pub fn window_app(pid: u32) -> Option<WindowApp> {
    #[cfg(target_os = "windows")]
    {
        crate::screenshare::window_app::of_pid(pid).map(|app| WindowApp {
            name: app.name,
            icon_png: app.icon_png,
        })
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = pid;
        None
    }
}

/// A small JPEG preview of one source, at most 320 px wide. On Windows and
/// Linux; elsewhere `None`, which the picker renders as a plain tile.
pub fn get_capture_source_thumbnail(
    capture_full_screen: bool,
    source_index: u32,
) -> Option<Vec<u8>> {
    #[cfg(any(target_os = "windows", target_os = "linux"))]
    {
        thumbnail::capture(capture_full_screen, source_index)
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    {
        let _ = (capture_full_screen, source_index);
        None
    }
}

/// The codecs this computer's GPU encodes a share in (`ARCHITECTURE.md`,
/// "Encoding a share on the GPU"): through Rift's own encoder on Windows, and
/// on Linux its NVENC or FFmpeg's VAAPI. There H264 is offered only if this
/// says so, since it is never encoded on the CPU. On macOS, VideoToolbox's
/// hardware encoder.
pub async fn gpu_video_codecs() -> Vec<VideoCodec> {
    #[cfg(desktop)]
    {
        tokio::task::spawn_blocking(crate::screenshare::encoder::gpu_codecs)
            .await
            .unwrap_or_default()
    }
    #[cfg(not(desktop))]
    {
        Vec::new()
    }
}

/// Applications playing audio, to pick a share's sound from: on Linux, with
/// the programs in `known` (heard before) that are running but quiet.
pub fn list_audio_sources(known: Vec<AudioSource>) -> Vec<AudioSource> {
    #[cfg(desktop)]
    {
        audio::list_sources(&known)
    }
    #[cfg(not(desktop))]
    {
        let _ = known;
        Vec::new()
    }
}
