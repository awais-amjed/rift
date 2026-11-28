//! H264 and H265 on a GPU through FFmpeg: its NVENC encoder for NVIDIA's GPUs on both
//! systems, its VAAPI encoder for Intel's and AMD's on Linux, and on Windows
//! its Quick Sync encoder for Intel's and its AMF encoder for AMD's.
//!
//! LiveKit has a VAAPI encoder of its own, but on AMD (RX 9070 XT, Mesa 26.2,
//! Oct 9 2026) it stalled the viewer for seconds at a time and made 34 of 60
//! pictures a second, where FFmpeg's `h264_vaapi` on the same GPU was clean.
//! Its NVENC encoder is built from NVIDIA's SDK samples, under a licence the
//! GPL client cannot carry; FFmpeg's reaches NVIDIA's driver through MIT
//! headers alone, opening its libraries at run time.
//! On Windows LiveKit has no GPU encoder at all, and Media Foundation's, which
//! Rift used before, ran past WebRTC's target whenever the target was below
//! what the picture cost, so it was dropped (`CALLS.md`, "Encoding a share on
//! the GPU").
//! FFmpeg cannot be linked into this crate beside libwebrtc, which carries
//! Chromium's FFmpeg under the same symbol names, so it lives in a library of
//! its own (`native/ffenc`), opened at run time. FFmpeg's VAAPI and AMF
//! encoders send the bitrate to the GPU only when they open, and its NVENC
//! encoder made a keyframe of every move, so the build patches them
//! (`third_party/ffmpeg/RIFT_PATCHES.md`).
#[cfg(target_os = "linux")]
use super::gpu_choice::{self, DmabufTarget};
use super::timings::EncodeTimes;
use super::worker::{self, EncodeError, Session, SharedSink, GOP_SECONDS};
use super::{h264, h265};
use super::{Encoded, EncoderInput, EncoderSettings, GpuCodec};
#[cfg(target_os = "windows")]
use crate::screenshare::capture_wgc;
#[cfg(target_os = "linux")]
use crate::screenshare::pw_stream::RiftDmabuf;
use crate::screenshare::rate_gate;
#[cfg(any(target_os = "linux", target_os = "windows"))]
use crate::screenshare::resolution;
use libloading::Library;
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::PathBuf;
use std::sync::OnceLock;
use std::time::{Duration, Instant};

/// The library's interface version this crate was written against
/// (`RIFT_FFENC_ABI` in `ffenc.h`).
const ABI: i32 = 15;

/// The library's name: in the bundle's `lib` folder on Linux, beside the app
/// on Windows.
#[cfg(target_os = "linux")]
const LIBRARY: &str = "lib/librift_ffenc.so";
#[cfg(target_os = "windows")]
const LIBRARY: &str = "rift_ffenc.dll";

/// What a test or bench points at a library built elsewhere.
const LIBRARY_ENV: &str = "RIFT_FFENC_LIB";

/// FFmpeg's log levels (`AV_LOG_*`); the library is asked for up to INFO.
const AV_LOG_WARNING: i32 = 24;
const AV_LOG_INFO: i32 = 32;

/// The peak the rate may reach over the average, in percent. At 100 the GPU
/// met the average to within a few percent at every rate WebRTC asked for
/// (Intel, Oct 9 2026); the library asks for variable bitrate, so a still
/// picture still costs next to nothing.
const PEAK_PERCENT: i32 = 100;

#[repr(C)]
struct Config {
    encoder: *const c_char,
    device: *const c_char,
    width: i32,
    height: i32,
    fps: i32,
    bitrate_bps: i64,
    peak_percent: i32,
    gop: i32,
    max_bitrate_bps: i64,
    delay_frames: i32,
    high: i32,
    /// Windows: the `ID3D11Device` a share's pictures are on, or null.
    d3d11_device: *mut c_void,
    /// NVENC's and AMF's rate buffer, in bits.
    buffer_bits: i64,
}

/// Where the upright picture goes inside the encoded size (`RiftRect`).
#[repr(C)]
struct Place {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
}

/// `rift_ffenc_send_dmabuf`'s answer for a format and modifier VAAPI would
/// not map (`RIFT_FFENC_IMPORT_FAILED`).
#[cfg(target_os = "linux")]
const IMPORT_FAILED: i32 = -0x5249_4D50;

/// FFmpeg's `AVERROR(EAGAIN)`: `rift_ffenc_repeat` before any picture on the GPU.
const AVERROR_EAGAIN: i32 = -11;

/// A picture on the GPU did not convert this time, and the one before went out
/// in its place (`RIFT_FFENC_SENT_LAST`): [`EncodeError::Instead`]. An older
/// library never says so, and the picture is then lost as it was before.
const SENT_LAST: i32 = 1;

#[repr(C)]
struct Packet {
    data: *const u8,
    len: usize,
    timestamp_us: i64,
    keyframe: i32,
}

/// The library's encoder functions, as `ffenc.h` declares them.
struct Api {
    open: unsafe extern "C" fn(*const Config, *mut c_char, usize) -> *mut c_void,
    driver: unsafe extern "C" fn(*const c_void) -> *const c_char,
    set_bitrate: unsafe extern "C" fn(*mut c_void, i64, i64),
    send: unsafe extern "C" fn(*mut c_void, *const u8, i64, i32) -> i32,
    #[cfg(target_os = "linux")]
    takes_dmabuf: unsafe extern "C" fn(*const c_void) -> i32,
    #[cfg(target_os = "linux")]
    send_dmabuf:
        unsafe extern "C" fn(*mut c_void, *const RiftDmabuf, *const Place, i64, i32) -> i32,
    #[cfg(target_os = "windows")]
    takes_d3d11: unsafe extern "C" fn(*const c_void) -> i32,
    #[cfg(target_os = "windows")]
    send_d3d11:
        unsafe extern "C" fn(*mut c_void, *mut c_void, i32, i32, *const Place, i64, i32) -> i32,
    repeat: unsafe extern "C" fn(*mut c_void, i64, i32) -> i32,
    receive: unsafe extern "C" fn(*mut c_void, *mut Packet) -> i32,
    close: unsafe extern "C" fn(*mut c_void),
}

/// The library's encoder functions, looked up once.
fn api() -> Result<&'static Api, String> {
    static API: OnceLock<Result<Api, String>> = OnceLock::new();
    API.get_or_init(|| {
        let library = library()?;
        // SAFETY: each symbol is looked up with the type ffenc.h gives it,
        // in a library `library` checked is of this interface.
        unsafe {
            Ok(Api {
                open: symbol(library, "rift_ffenc_open")?,
                driver: symbol(library, "rift_ffenc_driver")?,
                set_bitrate: symbol(library, "rift_ffenc_set_bitrate")?,
                send: symbol(library, "rift_ffenc_send")?,
                #[cfg(target_os = "linux")]
                takes_dmabuf: symbol(library, "rift_ffenc_takes_dmabuf")?,
                #[cfg(target_os = "linux")]
                send_dmabuf: symbol(library, "rift_ffenc_send_dmabuf")?,
                #[cfg(target_os = "windows")]
                takes_d3d11: symbol(library, "rift_ffenc_takes_d3d11")?,
                #[cfg(target_os = "windows")]
                send_d3d11: symbol(library, "rift_ffenc_send_d3d11")?,
                repeat: symbol(library, "rift_ffenc_repeat")?,
                receive: symbol(library, "rift_ffenc_receive")?,
                close: symbol(library, "rift_ffenc_close")?,
            })
        }
    })
    .as_ref()
    .map_err(Clone::clone)
}

/// The library, opened once and kept open, its version checked: also what
/// a Wayland share's PipeWire stream runs in (`pw_stream.rs`).
pub(crate) fn library() -> Result<&'static Library, String> {
    static LIBRARY: OnceLock<Result<Library, String>> = OnceLock::new();
    LIBRARY.get_or_init(load).as_ref().map_err(Clone::clone)
}

/// Where the library is: beside the app's other libraries, or where a test
/// says.
fn library_path() -> Option<PathBuf> {
    if let Some(path) = std::env::var_os(LIBRARY_ENV) {
        return Some(PathBuf::from(path));
    }
    let exe = std::env::current_exe().ok()?;
    Some(exe.parent()?.join(LIBRARY))
}

fn load() -> Result<Library, String> {
    let path = library_path().ok_or("no path to the FFmpeg library")?;
    // SAFETY: the library is Rift's own, built from native/ffenc, and runs no
    // code on load beyond FFmpeg's static initialisers.
    let library = unsafe { Library::new(&path) }
        .map_err(|e| crate::logging::load_failure("FFmpeg's library", &path, &e.to_string()))?;
    // SAFETY: each symbol is looked up with the type ffenc.h gives it, and the
    // version check refuses a library built for another interface.
    unsafe {
        let abi: unsafe extern "C" fn() -> i32 = symbol(&library, "rift_ffenc_abi")?;
        if abi() != ABI {
            return Err(format!("FFmpeg's library is version {}, not {ABI}", abi()));
        }
        let set_log: unsafe extern "C" fn(Option<extern "C" fn(i32, *const c_char)>, i32) =
            symbol(&library, "rift_ffenc_set_log")?;
        set_log(Some(log_line), AV_LOG_INFO);
    }
    Ok(library)
}

/// One of the library's functions.
///
/// # Safety
/// `T` must be the function's type as `ffenc.h` declares it.
pub(crate) unsafe fn symbol<T: Copy>(library: &Library, name: &str) -> Result<T, String> {
    let name = CString::new(name).map_err(|e| e.to_string())?;
    library
        .get::<T>(name.as_bytes_with_nul())
        .map(|symbol| *symbol)
        .map_err(|e| format!("FFmpeg's library has no {}: {e}", name.to_string_lossy()))
}

/// FFmpeg's own log lines, into the app's log.
extern "C" fn log_line(level: i32, line: *const c_char) {
    if line.is_null() {
        return;
    }
    // SAFETY: FFmpeg hands over a NUL-terminated line, alive for this call.
    let line = unsafe { CStr::from_ptr(line) }.to_string_lossy();
    if level <= AV_LOG_WARNING {
        log::warn!("ffmpeg: {line}");
    } else if level <= AV_LOG_INFO {
        log::info!("ffmpeg: {line}");
    } else {
        log::debug!("ffmpeg: {line}");
    }
}

/// An FFmpeg encoder that may make H264 here, and the GPU to open it on. Its
/// H265 is [`encoder_for`]'s.
struct Candidate {
    encoder: &'static CStr,
    /// As FFmpeg names the GPU; `None` leaves it to the driver.
    device: Option<CString>,
    /// What the logs call it until it has opened and named its driver.
    label: String,
}

/// The encoders worth trying, in order: NVENC, then VAAPI on each render
/// node, the Intel or AMD card with a display first, then the rest first to
/// last (`gpu_choice::vaapi_order`). NVIDIA's driver finds its own GPU, which
/// on a laptop with two is the NVIDIA one whichever drives the screen; under
/// X11 the pictures come from memory, so that does not matter. Under Wayland VAAPI
/// comes first: it takes the compositor's DMA-BUF and the picture never
/// comes to the CPU (`capture_pw.rs`), where NVENC takes it from memory on a
/// screen another GPU draws. On a screen NVIDIA's card draws alone NVENC comes
/// first again, with that card's render node, which opens its GL path to take
/// the DMA-BUF too when GPU capture is on (`gpu_choice::encoder_device`).
/// [`ENCODER_ENV`] names the one to try instead.
#[cfg(target_os = "linux")]
fn candidates() -> Vec<Candidate> {
    let on_wayland = super::super::capture_pw::on_wayland();
    let cards = gpu_choice::read_cards();
    let nvidia_node = on_wayland
        .then(|| gpu_choice::nvidia_draws_the_screen(&cards))
        .flatten();
    let nvenc = Candidate {
        encoder: c"h264_nvenc",
        device: nvidia_node.and_then(|node| CString::new(node).ok()),
        label: "NVENC".to_string(),
    };
    let mut candidates = Vec::new();
    let mut nodes: Vec<PathBuf> = std::fs::read_dir("/dev/dri")
        .into_iter()
        .flatten()
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| {
            path.file_name()
                .and_then(|name| name.to_str())
                .is_some_and(|name| name.starts_with("renderD"))
        })
        .collect();
    nodes.sort();
    gpu_choice::vaapi_order(&mut nodes, &cards);
    candidates.extend(nodes.into_iter().filter_map(|node| {
        Some(Candidate {
            encoder: c"h264_vaapi",
            device: Some(CString::new(node.to_string_lossy().as_bytes()).ok()?),
            label: format!("VAAPI on {}", node.display()),
        })
    }));
    if on_wayland && nvidia_node.is_none() {
        candidates.push(nvenc);
    } else {
        candidates.insert(0, nvenc);
    }
    named_only(candidates)
}

/// Where a Wayland share's DMA-BUF is offered for: the GPU of what encodes H264
/// here, when that takes one. `None` sends a share to libwebrtc's capturer
/// (`capture_pw::takes_rifts_stream`).
#[cfg(target_os = "linux")]
pub(crate) fn dmabuf_target() -> Option<DmabufTarget> {
    let (candidate, _, takes_dmabuf) = h264_encoder()?;
    let nvenc = candidate.encoder == c"h264_nvenc";
    let takes_dmabuf = if nvenc {
        nvenc_gl_opens(candidate)
    } else {
        *takes_dmabuf
    };
    gpu_choice::target_for(
        candidate
            .device
            .as_ref()
            .and_then(|node| node.to_str().ok()),
        nvenc,
        takes_dmabuf,
    )
}

/// Whether NVENC's GL side opens here. Asked once, by the first share with GPU
/// capture on and never otherwise, since [`h264_encoder`]'s look at the GPU
/// leaves that side out.
#[cfg(target_os = "linux")]
fn nvenc_gl_opens(candidate: &Candidate) -> bool {
    static OPENS: OnceLock<bool> = OnceLock::new();
    *OPENS.get_or_init(|| {
        if candidate.device.is_none() {
            return false;
        }
        let Ok(api) = api() else { return false };
        let probe = EncoderSettings {
            gpu_capture: true,
            ..probe_settings()
        };
        match open_raw(api, &probe, candidate) {
            Ok(raw) => {
                // SAFETY: `raw` is a live encoder from this library, closed
                // right after.
                let opens = unsafe {
                    let opens = (api.takes_dmabuf)(raw) != 0;
                    (api.close)(raw);
                    opens
                };
                log::info!(
                    "encoder: {} {} DMA-BUFs",
                    candidate.label,
                    if opens { "takes" } else { "takes no" }
                );
                opens
            }
            Err(reason) => {
                log::info!("encoder: {} with its GL side: {reason}", candidate.label);
                false
            }
        }
    })
}

/// The FFmpeg encoder for `codec` on the GPU `h264_encoder` found: the same API,
/// so the share's picture reaches it the same way.
fn encoder_for(codec: GpuCodec, h264: &'static CStr) -> &'static CStr {
    match (codec, h264.to_bytes()) {
        (GpuCodec::H265, b"h264_nvenc") => c"hevc_nvenc",
        (GpuCodec::H265, b"h264_vaapi") => c"hevc_vaapi",
        (GpuCodec::H265, b"h264_qsv") => c"hevc_qsv",
        (GpuCodec::H265, b"h264_amf") => c"hevc_amf",
        _ => h264,
    }
}

/// What the look at an encoder opens it for: H264 as a share asks for it, on
/// nothing NVENC would need its GL side for.
fn probe_settings() -> EncoderSettings {
    EncoderSettings {
        codec: GpuCodec::H264,
        width: 640,
        height: 360,
        fps: 30,
        max_bitrate_bps: 1_000_000,
        start_bitrate_bps: 1_000_000,
        // Probed for what a share asks of it.
        h264_high: super::SEND_H264_HIGH,
        gpu_capture: false,
    }
}

/// The encoders worth trying, in order: NVIDIA's, AMD's, then Intel's. Each
/// vendor's driver finds its own GPU, so there is no adapter to name; a PC
/// with Intel graphics beside an NVIDIA or AMD card gets the card's encoder,
/// as on Linux. With GPU capture on, Windows Graphics Capture opens its device
/// on that card's adapter ([`takes_textures`]), so its pictures reach the
/// encoder as D3D11 textures; without it they come from memory, and which GPU
/// the screen is on does not matter. AMD's (`h264_amf`) followed a moved rate like the other
/// two on an RX 9070 XT (Oct 11 2026, `GPU_ENCODING_AMD_WINDOWS_RESULTS.md` on
/// the `gpu-encoding` branch). [`ENCODER_ENV`] names the one to try instead.
#[cfg(target_os = "windows")]
fn candidates() -> Vec<Candidate> {
    const ENCODERS: [(&CStr, &str); 3] = [
        (c"h264_nvenc", "NVENC"),
        (c"h264_amf", "AMF"),
        (c"h264_qsv", "Quick Sync"),
    ];
    named_only(
        ENCODERS
            .into_iter()
            .map(|(encoder, label)| Candidate {
                encoder,
                device: None,
                label: label.to_string(),
            })
            .collect(),
    )
}

/// The one FFmpeg encoder to try, by FFmpeg's name: Quick Sync on a PC that
/// would pick its NVIDIA or AMD card, or VAAPI on a Linux laptop with NVIDIA's
/// beside it, for a test or a bench.
const ENCODER_ENV: &str = "RIFT_FFENC_ENCODER";

/// `candidates` without those [`ENCODER_ENV`] leaves out. A test also skips
/// NVENC with `GPU_NO_NVENC`, to run VAAPI on a computer with both.
fn named_only(candidates: Vec<Candidate>) -> Vec<Candidate> {
    let named = std::env::var(ENCODER_ENV).ok();
    #[cfg(test)]
    let no_nvenc = std::env::var_os("GPU_NO_NVENC").is_some();
    #[cfg(not(test))]
    let no_nvenc = false;
    candidates
        .into_iter()
        .filter(|candidate| match &named {
            Some(named) => candidate.encoder.to_str() == Ok(named.as_str()),
            None => true,
        })
        .filter(|candidate| !(no_nvenc && candidate.encoder == c"h264_nvenc"))
        .collect()
}

/// The encoder that makes H264 here, its driver's name, and whether it takes a
/// DMA-BUF: the first [`candidates`] entry that opens. Found once, since opening one takes a
/// moment and the GPUs do not change under a running app.
fn h264_encoder() -> Option<&'static (Candidate, String, bool)> {
    static ENCODER: OnceLock<Option<(Candidate, String, bool)>> = OnceLock::new();
    ENCODER
        .get_or_init(|| {
            let api = match api() {
                Ok(api) => api,
                Err(reason) => {
                    log::info!("encoder: no FFmpeg here: {reason}");
                    return None;
                }
            };
            for candidate in candidates() {
                let probe = probe_settings();
                match open_raw(api, &probe, &candidate) {
                    Ok(raw) => {
                        // SAFETY: `raw` is a live encoder from this library,
                        // closed right after.
                        let driver = unsafe { driver_name(api, raw) };
                        #[cfg(target_os = "linux")]
                        let takes_dmabuf = unsafe { (api.takes_dmabuf)(raw) != 0 };
                        #[cfg(not(target_os = "linux"))]
                        let takes_dmabuf = false;
                        unsafe { (api.close)(raw) };
                        log::info!("encoder: {} ({driver}) encodes H264", candidate.label);
                        return Some((candidate, driver, takes_dmabuf));
                    }
                    Err(reason) => {
                        log::info!("encoder: no H264 from {}: {reason}", candidate.label)
                    }
                }
            }
            None
        })
        .as_ref()
}

/// The PCI vendor of the adapter what encodes H264 here needs a Windows Graphics
/// Capture picture on, when it takes one on the GPU: the capture opens its
/// device there. `None` keeps the share on libwebrtc's capturer.
#[cfg(target_os = "windows")]
pub(crate) fn takes_textures() -> Option<u32> {
    h264_encoder().and_then(|(candidate, ..)| texture_vendor(candidate.encoder))
}

/// Which encoders take the picture on the GPU, and on whose adapter. AMF was
/// let on only by a variable until it had run on an AMD card
/// (`STEP1_AMD.md`).
#[cfg(target_os = "windows")]
fn texture_vendor(encoder: &CStr) -> Option<u32> {
    match encoder.to_bytes() {
        b"h264_nvenc" => Some(0x10de),
        b"h264_qsv" => Some(0x8086),
        b"h264_amf" => Some(0x1002),
        _ => None,
    }
}

/// Whether the GPU that encodes H264 here also encodes H265. Only that GPU is
/// asked: capture is set up for the one encoder (`dmabuf_target`), and a share
/// moving down from H265 to H264 keeps its way of reaching the GPU. Found once.
fn h265_opens() -> bool {
    static OPENS: OnceLock<bool> = OnceLock::new();
    *OPENS.get_or_init(|| {
        let (Ok(api), Some((candidate, ..))) = (api(), h264_encoder()) else {
            return false;
        };
        let probe = EncoderSettings {
            codec: GpuCodec::H265,
            ..probe_settings()
        };
        match open_raw(api, &probe, candidate) {
            Ok(raw) => {
                // SAFETY: `raw` is a live encoder from this library, closed
                // right after.
                let driver = unsafe { driver_name(api, raw) };
                unsafe { (api.close)(raw) };
                log::info!("encoder: {} ({driver}) encodes H265", candidate.label);
                true
            }
            Err(reason) => {
                log::info!("encoder: no H265 from {}: {reason}", candidate.label);
                false
            }
        }
    })
}

/// Whether FFmpeg will encode `codec` on a GPU here. Asked once per run.
pub(crate) fn opens(codec: GpuCodec) -> bool {
    #[cfg(test)]
    if super::test_hooks::NO_GPU.load(std::sync::atomic::Ordering::Relaxed) {
        return false;
    }
    match codec {
        GpuCodec::H264 => h264_encoder().is_some(),
        GpuCodec::H265 => h265_opens(),
    }
}

/// NVENC's `delay` for a share at `fps`: 2 above 60 fps, which has it hold
/// one picture while the next goes in, and 0, nothing held, at 60 and below.
///
/// FFmpeg's NVENC waits for each picture to be encoded before taking the
/// next, and NVIDIA's driver drops an RTX 3070 Ti Laptop to its idle clocks
/// (P8, video 555 MHz) a few seconds into a share, after which a 1080p
/// picture took 11.4 ms: 87 fps at 120. Holding one, the wait overlaps the
/// next picture: 1.4 ms a picture, the GPU settling at P3, and the viewer at
/// 118.0 fps (Oct 16 2026, Windows). On Linux the same GPU stayed at P0 and
/// made 120 either way, a picture taking 0.3 ms to send held and 2.1 ms not
/// (same day, a 960x1000 window). At 60 the wait fits in a picture's time, so
/// nothing is held, and the picture is not a frame later. FFmpeg hands a
/// picture out once `delay` are ready or waiting, and the newest is ready as
/// soon as it is in, so 1 holds nothing.
///
/// A picture held comes out when the next goes in, so the encoder's thread
/// sends a still screen's last one again to bring it out
/// (`Session::holds_one_back`, `worker.rs`).
fn delay_frames(fps: u32) -> i32 {
    if fps > 60 {
        2
    } else {
        0
    }
}

fn open_raw(
    api: &Api,
    settings: &EncoderSettings,
    candidate: &Candidate,
) -> Result<*mut c_void, String> {
    #[cfg(target_os = "linux")]
    let device = gpu_choice::encoder_device(
        candidate.device.as_ref(),
        candidate.encoder == c"h264_nvenc",
        settings.gpu_capture,
    );
    #[cfg(not(target_os = "linux"))]
    let device = candidate.device.as_ref();
    // Held until the call returns, which takes a reference of its own.
    #[cfg(target_os = "windows")]
    let d3d11_device = settings
        .gpu_capture
        .then(capture_wgc::share_device)
        .flatten();
    #[cfg(target_os = "windows")]
    let d3d11_raw = {
        use windows::core::Interface;
        d3d11_device
            .as_ref()
            .map_or(std::ptr::null_mut(), |device| device.as_raw())
    };
    #[cfg(not(target_os = "windows"))]
    let d3d11_raw = std::ptr::null_mut();
    let config = Config {
        encoder: encoder_for(settings.codec, candidate.encoder).as_ptr(),
        device: device.map_or(std::ptr::null(), |device| device.as_ptr()),
        width: settings.width as i32,
        height: settings.height as i32,
        fps: settings.fps as i32,
        bitrate_bps: i64::from(worker::start_bitrate(settings)),
        peak_percent: PEAK_PERCENT,
        gop: (settings.fps * GOP_SECONDS) as i32,
        max_bitrate_bps: i64::from(settings.max_bitrate_bps),
        delay_frames: delay_frames(settings.fps),
        high: i32::from(settings.h264_high),
        d3d11_device: d3d11_raw,
        buffer_bits: i64::from(rate_gate::encoder_buffer_bits(worker::start_bitrate(
            settings,
        ))),
    };
    let mut error = [0 as c_char; 256];
    // SAFETY: `config` and the strings it points at outlive the call, and
    // `error` is as long as it is said to be.
    let raw = unsafe { (api.open)(&config, error.as_mut_ptr(), error.len()) };
    if raw.is_null() {
        // SAFETY: the library writes a NUL-terminated reason into `error`.
        let reason = unsafe { CStr::from_ptr(error.as_ptr()) }.to_string_lossy();
        return Err(if reason.is_empty() {
            "the encoder did not open".to_string()
        } else {
            reason.into_owned()
        });
    }
    Ok(raw)
}

/// # Safety
/// `raw` must be a live encoder from `api`.
unsafe fn driver_name(api: &Api, raw: *const c_void) -> String {
    let name = (api.driver)(raw);
    if name.is_null() {
        return "an unnamed driver".to_string();
    }
    CStr::from_ptr(name).to_string_lossy().into_owned()
}

/// FFmpeg's encoder opened for a share, as the encoder thread drives it.
pub(super) struct FfmpegSession {
    api: &'static Api,
    raw: *mut c_void,
    sink: SharedSink,
    settings: EncoderSettings,
    candidate: &'static Candidate,
    /// Pictures encoded so far, and whether the encoder was opened again
    /// after failing the first.
    pictures: u64,
    reopened: bool,
    /// A keyframe sent without its parameter sets gets the last ones put back
    /// in front, since a viewer can only start from one that has them.
    parameter_sets: Parameters,
    /// Where each picture's time goes, for the log.
    times: EncodeTimes,
    /// Whether the last picture was on the GPU, which the library keeps there
    /// for a still screen's repeats; one from memory is not kept.
    repeatable: bool,
    /// The last rate moved to, put back on an encoder opened again.
    last_rate: Option<(u32, u32)>,
}

// SAFETY: the encoder is used from the one thread that owns the session.
unsafe impl Send for FfmpegSession {}

/// Open FFmpeg's encoder on the GPU [`opens`] found, delivering to `sink`.
pub(super) fn open(
    settings: &EncoderSettings,
    sink: SharedSink,
) -> Result<(FfmpegSession, String), String> {
    let api = api()?;
    let (candidate, ..) = h264_encoder().ok_or("no GPU here encodes H264 through FFmpeg")?;
    let raw = open_raw(api, settings, candidate)?;
    // The encoder just opened, not the H264 one it was found by: an H265
    // share named NVIDIA's H.264 encoder.
    // SAFETY: `raw` is a live encoder from this library.
    let driver = unsafe { driver_name(api, raw) };
    Ok((
        FfmpegSession {
            api,
            raw,
            sink,
            settings: *settings,
            candidate,
            pictures: 0,
            reopened: false,
            parameter_sets: Parameters::for_codec(settings.codec),
            times: EncodeTimes::default(),
            repeatable: false,
            last_rate: None,
        },
        format!("{} ({driver})", candidate.label),
    ))
}

/// The parameter sets kept for a share, in its codec's own form.
enum Parameters {
    H264(h264::ParameterSets),
    H265(h265::ParameterSets),
}

impl Parameters {
    fn for_codec(codec: GpuCodec) -> Parameters {
        match codec {
            GpuCodec::H264 => Parameters::H264(h264::ParameterSets::default()),
            GpuCodec::H265 => Parameters::H265(h265::ParameterSets::default()),
        }
    }

    fn is_keyframe(&self, payload: &[u8]) -> bool {
        match self {
            Parameters::H264(_) => h264::is_idr(payload),
            Parameters::H265(_) => h265::is_keyframe(payload),
        }
    }

    fn complete(&mut self, payload: Vec<u8>) -> Vec<u8> {
        match self {
            Parameters::H264(sets) => sets.complete(payload),
            Parameters::H265(sets) => sets.complete(payload),
        }
    }
}

impl Session for FfmpegSession {
    fn set_bitrate(&mut self, bps: u32, buffer_bits: u32) -> Result<(), String> {
        // SAFETY: `raw` is live until the session drops.
        unsafe { (self.api.set_bitrate)(self.raw, i64::from(bps), i64::from(buffer_bits)) };
        self.last_rate = Some((bps, buffer_bits));
        Ok(())
    }

    fn encode(&mut self, input: &EncoderInput, keyframe: bool) -> Result<(), EncodeError> {
        match self.encode_once(input, keyframe) {
            // Intel's driver (Alder Lake, Oct 9 2026) failed about one first
            // picture in four inside the app, asked exactly what it is asked
            // when it works; opened again, it works. A failure later on is the
            // encoder's, and the share moves to VP9.
            Err(EncodeError::Failed(reason)) if self.pictures == 0 && !self.reopened => {
                log::warn!(
                    "encoder: the first picture failed ({reason}); opening the encoder again"
                );
                self.reopened = true;
                // Closed first, so a GPU at its limit of encoders does not
                // refuse the new one (`CALLS.md`). A failed open leaves `raw`
                // null, which closing again ignores, and the share moves on.
                // SAFETY: the old encoder is closed once, here, and replaced.
                unsafe { (self.api.close)(self.raw) };
                self.raw = std::ptr::null_mut();
                self.raw = open_raw(self.api, &self.settings, self.candidate)
                    .map_err(EncodeError::Failed)?;
                if let Some((bps, buffer_bits)) = self.last_rate {
                    self.set_bitrate(bps, buffer_bits)
                        .map_err(EncodeError::Failed)?;
                }
                self.encode_once(input, true)
            }
            result => result,
        }
    }

    fn repeat(&mut self, timestamp_us: i64, keyframe: bool) -> Result<bool, String> {
        if !self.repeatable {
            return Ok(false);
        }
        let started = Instant::now();
        // SAFETY: `raw` is live; the picture repeated is the library's own.
        let sent = unsafe { (self.api.repeat)(self.raw, timestamp_us, i32::from(keyframe)) };
        if sent == AVERROR_EAGAIN {
            return Ok(false);
        }
        if sent < 0 {
            return Err(format!("FFmpeg refused to repeat a picture ({sent})"));
        }
        self.receive(started)?;
        Ok(true)
    }

    fn holds_one_back(&self) -> bool {
        // Only NVENC reads the delay (`ffenc.c`), and holds one from 2 up.
        self.candidate.encoder == c"h264_nvenc" && delay_frames(self.settings.fps) > 1
    }

    #[cfg(target_os = "linux")]
    fn takes_gpu_picture(&self) -> bool {
        // SAFETY: `raw` is live.
        unsafe { (self.api.takes_dmabuf)(self.raw) != 0 }
    }

    #[cfg(target_os = "windows")]
    fn takes_gpu_picture(&self) -> bool {
        // SAFETY: `raw` is live.
        unsafe { (self.api.takes_d3d11)(self.raw) != 0 }
    }
}

impl FfmpegSession {
    fn encode_once(&mut self, input: &EncoderInput, keyframe: bool) -> Result<(), EncodeError> {
        let started = Instant::now();
        let sent = match input {
            EncoderInput::Nv12(frame) => {
                if !frame.fits(self.settings.width, self.settings.height) {
                    return Err(EncodeError::Failed(format!(
                        "a picture of {} bytes is not {}x{}",
                        frame.data.len(),
                        self.settings.width,
                        self.settings.height
                    )));
                }
                // SAFETY: `raw` is live, the picture is as long as the library
                // reads, and it is copied before the call returns.
                let code = unsafe {
                    (self.api.send)(
                        self.raw,
                        frame.data.as_ptr(),
                        frame.timestamp_us,
                        i32::from(keyframe),
                    )
                };
                if code < 0 {
                    return Err(EncodeError::Failed(format!(
                        "FFmpeg refused a picture ({code})"
                    )));
                }
                self.repeatable = false;
                Ok(())
            }
            #[cfg(target_os = "linux")]
            EncoderInput::DmaBuf(frame) => self.send_dmabuf(frame, keyframe),
            #[cfg(target_os = "windows")]
            EncoderInput::Wgc(frame) => self.send_wgc(frame, keyframe),
        };
        // The picture that went out in this one's place is collected too.
        if !matches!(sent, Ok(()) | Err(EncodeError::Instead)) {
            return sent;
        }
        self.receive(started).map_err(EncodeError::Failed)?;
        sent
    }

    /// Hand the library a DMA-BUF, letterboxed into the encoded size by the
    /// same rule as a picture from memory (`frames::fit`).
    #[cfg(target_os = "linux")]
    fn send_dmabuf(
        &mut self,
        frame: &super::DmaBufFrame,
        keyframe: bool,
    ) -> Result<(), EncodeError> {
        if !self.takes_gpu_picture() {
            return Err(EncodeError::Failed(format!(
                "{} takes no DMA-BUF",
                self.candidate.label
            )));
        }
        let Some(dmabuf) = frame.picture.dmabuf() else {
            return Err(EncodeError::Failed(
                "a picture in memory was sent as a DMA-BUF".to_string(),
            ));
        };
        let target = resolution::Size {
            width: self.settings.width,
            height: self.settings.height,
        };
        let place = resolution::letterbox(frame.picture.size(), target).map(|rect| Place {
            x: rect.x as i32,
            y: rect.y as i32,
            width: rect.width as i32,
            height: rect.height as i32,
        });
        // SAFETY: `raw` is live, and the buffer and its fds stay the
        // picture's until after the call returns, by which the GPU has
        // copied it.
        let sent = unsafe {
            (self.api.send_dmabuf)(
                self.raw,
                dmabuf,
                place
                    .as_ref()
                    .map_or(std::ptr::null(), |place| place as *const Place),
                frame.timestamp_us,
                i32::from(keyframe),
            )
        };
        if sent == IMPORT_FAILED {
            return Err(EncodeError::ImportFailed {
                drm_format: dmabuf.drm_format,
                modifier: dmabuf.modifier,
            });
        }
        if sent < 0 {
            return Err(EncodeError::Failed(format!(
                "FFmpeg refused a DMA-BUF ({sent})"
            )));
        }
        self.repeatable = true;
        if sent == SENT_LAST {
            return Err(EncodeError::Instead);
        }
        Ok(())
    }

    /// Hand the library a Windows Graphics Capture picture, letterboxed into the
    /// encoded size by the same rule as a picture from memory.
    #[cfg(target_os = "windows")]
    fn send_wgc(&mut self, frame: &super::WgcFrame, keyframe: bool) -> Result<(), EncodeError> {
        if !self.takes_gpu_picture() {
            return Err(EncodeError::Failed(format!(
                "{} takes no GPU picture",
                self.candidate.label
            )));
        }
        let target = resolution::Size {
            width: self.settings.width,
            height: self.settings.height,
        };
        let size = frame.picture.size();
        let place = resolution::letterbox(size, target).map(|rect| Place {
            x: rect.x as i32,
            y: rect.y as i32,
            width: rect.width as i32,
            height: rect.height as i32,
        });
        // SAFETY: `raw` is live, and the picture holds its texture past the call.
        let sent = unsafe {
            (self.api.send_d3d11)(
                self.raw,
                frame.picture.texture(),
                size.width as i32,
                size.height as i32,
                place
                    .as_ref()
                    .map_or(std::ptr::null(), |place| place as *const Place),
                frame.timestamp_us,
                i32::from(keyframe),
            )
        };
        if sent < 0 {
            return Err(EncodeError::Failed(format!(
                "FFmpeg refused a GPU picture ({sent})"
            )));
        }
        self.repeatable = true;
        if sent == SENT_LAST {
            return Err(EncodeError::Instead);
        }
        Ok(())
    }

    /// Hand the sink what the encoder has ready, for a picture sent at
    /// `started`.
    fn receive(&mut self, started: Instant) -> Result<(), String> {
        let send = started.elapsed();
        let mut deliver = Duration::ZERO;
        loop {
            let mut packet = Packet {
                data: std::ptr::null(),
                len: 0,
                timestamp_us: 0,
                keyframe: 0,
            };
            // SAFETY: `raw` is live; the packet's bytes stay valid until the
            // next call, and are copied out before it.
            let got = unsafe { (self.api.receive)(self.raw, &mut packet) };
            if got < 0 {
                return Err(format!("FFmpeg failed a picture ({got})"));
            }
            if got == 0 || packet.data.is_null() {
                self.pictures += 1;
                self.note_times(send, started.elapsed() - send - deliver, deliver);
                return Ok(());
            }
            // SAFETY: as above.
            let payload = unsafe { std::slice::from_raw_parts(packet.data, packet.len) };
            let delivering = Instant::now();
            let keyframe = packet.keyframe != 0 || self.parameter_sets.is_keyframe(payload);
            let payload = self.parameter_sets.complete(payload.to_vec());
            self.sink.lock().unwrap().deliver(Encoded {
                payload: &payload,
                timestamp_us: packet.timestamp_us,
                keyframe,
            });
            deliver += delivering.elapsed();
        }
    }

    /// Count one picture's times, and say them every few seconds.
    fn note_times(&mut self, send: Duration, encode: Duration, deliver: Duration) {
        self.times.add(send, encode, deliver);
        if let Some(report) = self.times.report(Instant::now()) {
            log::info!(
                "encoder: {}: send {:.1} ms, encode {:.1} ms, deliver {:.1} ms a picture over {} \
                 (longest {:.1})",
                self.candidate.label,
                report.send_ms,
                report.encode_ms,
                report.deliver_ms,
                report.pictures,
                report.longest_ms,
            );
        }
    }
}

impl Drop for FfmpegSession {
    fn drop(&mut self) {
        // SAFETY: the encoder is closed once, here.
        unsafe { (self.api.close)(self.raw) };
    }
}

#[cfg(all(test, target_os = "windows"))]
mod tests {
    use super::*;

    #[test]
    fn nvenc_takes_textures_on_nvidia() {
        assert_eq!(texture_vendor(c"h264_nvenc"), Some(0x10de));
    }

    #[test]
    fn amf_takes_textures_on_amd() {
        assert_eq!(texture_vendor(c"h264_amf"), Some(0x1002));
    }

    #[test]
    fn quick_sync_takes_textures_on_intel() {
        assert_eq!(texture_vendor(c"h264_qsv"), Some(0x8086));
    }

    #[test]
    fn nothing_else_takes_textures() {
        assert_eq!(texture_vendor(c"h264_mf"), None);
        assert_eq!(texture_vendor(c"libx264"), None);
    }
}
