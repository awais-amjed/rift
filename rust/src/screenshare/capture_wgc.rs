//! A Windows share on Rift's own Windows Graphics Capture session
//! (`docs/gpu-codecs/STEP1_WINDOWS.md`): each picture stays on the GPU and goes
//! to NVENC on the same device, drawn into NV12 by ffenc. A whole screen on
//! Windows 10, where that session would draw a yellow border, is duplicated with
//! DXGI on the same device instead ([`dxgi`]). When any of it refuses, the share
//! runs on libwebrtc's capturer as before, with no second picker, since Rift's
//! own list chose the source.
//!
//! Read from OBS's `libobs-winrt/winrt-capture.cpp`, FFmpeg's
//! `vsrc_gfxcapture_winrt.cpp` and Sunshine's `display_wgc.cpp`. As FFmpeg and
//! Sunshine do, the frame pool is free-threaded, so nothing here needs a message
//! loop. As FFmpeg does, `graphicscapture.dll` is kept loaded, since letting it
//! unload with WinRT's teardown crashes.
use super::capture::{self, CaptureRequest, Command, Feed, Progress, Recapture, SharedWindow};
use super::encoder::{self, GpuCodec};
use super::exclusive::{self, QuietRun, Run};
use super::frames::now_us;
use super::game_mouse::{self, CursorGate};
use super::gpu_feed::{GpuFeed, Picture};
use super::latest::{self, Putter, Taker};
use super::pacer::{self, Pacer};
use super::resolution::Size;
use super::sources;
use crate::api::screenshare::types::{ScreenshareEvent, VideoCodec};
use livekit::webrtc::desktop_capturer::{
    CaptureSource as Source, DesktopCaptureSourceType, DesktopCapturer,
};
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex, OnceLock, Weak};
use std::thread;
use std::time::{Duration, Instant};
use tokio::sync::mpsc::UnboundedSender;
use windows::core::{factory, Interface, Ref, BOOL, HSTRING};
use windows::Foundation::{TimeSpan, TypedEventHandler};
use windows::Graphics::Capture::{
    Direct3D11CaptureFrame, Direct3D11CaptureFramePool, GraphicsCaptureItem, GraphicsCaptureSession,
};
use windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
use windows::Graphics::DirectX::DirectXPixelFormat;
use windows::Graphics::SizeInt32;
use windows::Win32::Foundation::{HMODULE, HWND, LPARAM, RECT};
use windows::Win32::Graphics::Direct3D::{D3D_DRIVER_TYPE_UNKNOWN, D3D_FEATURE_LEVEL};
use windows::Win32::Graphics::Direct3D10::ID3D10Multithread;
use windows::Win32::Graphics::Direct3D11::{
    D3D11CreateDevice, ID3D11Device, ID3D11Texture2D, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
    D3D11_SDK_VERSION, D3D11_TEXTURE2D_DESC,
};
use windows::Win32::Graphics::Dxgi::{
    CreateDXGIFactory1, IDXGIAdapter1, IDXGIDevice, IDXGIFactory1, DXGI_ADAPTER_FLAG_SOFTWARE,
};
use windows::Win32::Graphics::Gdi::{
    EnumDisplayDevicesW, EnumDisplayMonitors, GetMonitorInfoW, DISPLAY_DEVICEW, HDC, HMONITOR,
    MONITORINFO, MONITORINFOEXW,
};
use windows::Win32::System::LibraryLoader::{LoadLibraryExW, LOAD_LIBRARY_SEARCH_SYSTEM32};
use windows::Win32::System::WinRT::Direct3D11::{
    CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess,
};
use windows::Win32::System::WinRT::Graphics::Capture::IGraphicsCaptureItemInterop;
use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};

mod cursor;
mod dxgi;
mod hdr;

/// How often the capture thread looks for a stop, an ended window or a new rate.
/// The pictures themselves never wait on it.
const POLL: Duration = Duration::from_millis(50);

/// How often the processing thread looks for a new feed on a still screen.
const QUIET: Duration = Duration::from_millis(100);

/// How long a session may give no picture before a new one is opened on the same
/// source. A session a driver reset left behind gives nothing, and the share
/// showed its last picture for good (Nov 2 2026, `dxcap -forcetdr`; stopping and
/// starting the share mended it). A still source can be as quiet: Windows sends a
/// picture as the source or the screen around it is drawn, which on a busy
/// desktop is often (20 a second for a still window here) but on an idle one may
/// be never. A new session always gives a first picture, so a quiet source costs
/// one new session this often.
const QUIET_FOR: Duration = Duration::from_secs(2);

/// How long a new session has to give its first picture before another is
/// opened in its place.
const FIRST_WITHIN: Duration = Duration::from_secs(2);

/// How many new sessions in a row may give nothing before the share goes to
/// libwebrtc's capturer, about 12 s after the pictures stopped. A reset takes
/// seconds to settle: a session opened 2 s into one gave nothing, and so did
/// libwebrtc's capturer started 5 s in, which failed at once and ended the share
/// (Nov 2 2026, `dxcap -forcetdr` in the app).
const SESSIONS: u32 = 5;

/// [`SESSIONS`] for a share no session has given a picture yet, handed over 4 s
/// in. The share stops waiting for its first picture at 10 s
/// (`session::FIRST_FRAME_TIMEOUT`), and in that time also opens an encoder twice
/// and waits for libwebrtc's capturer: handed over after two new sessions, 6 s
/// in, the share started 6.9 and 8.9 s after it was asked for (Nov 2 2026).
const SESSIONS_FIRST: u32 = 1;

/// How often the shared screen's HDR state and brightness are read again: a
/// window moved to another screen, HDR turned on or off, or the SDR slider
/// moved in Windows' settings.
const LIGHT_EVERY: Duration = Duration::from_secs(2);

/// The frame pool's buffers. A picture can wait in this module's mailbox, wait for
/// the encoder and be drawn by it at once, and the pool needs one to write into.
const POOL_BUFFERS: i32 = 4;

/// One picture from the frame pool, or from a screen's duplication. The buffer
/// goes back when the last holder drops it.
pub(crate) struct WgcPicture {
    held: Held,
    texture: ID3D11Texture2D,
    size: Size,
}

/// What a picture holds its texture in.
enum Held {
    Frame(Direct3D11CaptureFrame),
    /// One of a duplication's copies, free again once this goes.
    Copied(#[allow(dead_code)] Arc<dxgi::Copy>),
}

// SAFETY: the frame is free-threaded, and only `gpu-encoder` reads the texture,
// through a device made multithread-protected.
unsafe impl Send for WgcPicture {}
unsafe impl Sync for WgcPicture {}

impl WgcPicture {
    fn copied(copy: Arc<dxgi::Copy>, size: Size) -> WgcPicture {
        WgcPicture {
            texture: copy.texture().clone(),
            held: Held::Copied(copy),
            size,
        }
    }

    pub(crate) fn size(&self) -> Size {
        self.size
    }

    /// The `ID3D11Texture2D`, alive as long as this picture is.
    pub(crate) fn texture(&self) -> *mut c_void {
        self.texture.as_raw()
    }
}

impl Drop for WgcPicture {
    fn drop(&mut self) {
        if let Held::Frame(frame) = &self.held {
            let _ = frame.Close();
        }
    }
}

/// The running share's device, on which its pictures are and on which its encoder
/// has to open. Held only for a share's life, so what a share opened on the GPU
/// goes with it.
static SHARE_DEVICE: Mutex<Option<SharedDevice>> = Mutex::new(None);

struct SharedDevice(ID3D11Device);

// SAFETY: a D3D11 device is free-threaded; only its immediate context is not, and
// this device's is multithread-protected. It is used by `gpu-encoder`, the
// duplication thread and the frame pool's thread, each holding the device's
// lock across any run of state and draw calls.
unsafe impl Send for SharedDevice {}

/// The device an encoder opening now should take pictures on, if any.
pub(crate) fn share_device() -> Option<ID3D11Device> {
    SHARE_DEVICE
        .lock()
        .unwrap()
        .as_ref()
        .map(|held| held.0.clone())
}

/// A share's device, made [`SHARE_DEVICE`] while this is held and cleared
/// when it goes, however the share ends.
///
/// It outlives the session when a feed reading memory took the share to
/// libwebrtc's capturer ([`Handoff::ReadsMemory`]): an encoder opened while it
/// runs there, as for a move from VP9 back to H265, then opens on this device,
/// and the share comes back to Rift's session on it (`capture::spawn`). Cleared
/// with it, as before, the encoder opened without the device and the share
/// stayed on libwebrtc's capturer, its pictures through memory, to the end
/// (Nov 8 2026, `STEP4_AMD_WINDOWS.md`).
pub(super) struct HeldDevice {
    device: ID3D11Device,
    winrt: IDirect3DDevice,
}

impl HeldDevice {
    fn share(device: ID3D11Device, winrt: IDirect3DDevice) -> HeldDevice {
        *SHARE_DEVICE.lock().unwrap() = Some(SharedDevice(device.clone()));
        HeldDevice { device, winrt }
    }

    fn removed(&self) -> Option<windows::core::Error> {
        // SAFETY: a question of a device this thread holds.
        unsafe { self.device.GetDeviceRemovedReason() }.err()
    }
}

impl Drop for HeldDevice {
    fn drop(&mut self) {
        *SHARE_DEVICE.lock().unwrap() = None;
    }
}

/// How a share went on Rift's own capture.
pub(super) enum Handoff {
    /// It ran, and is over.
    Done,
    /// Not here, or not any more: libwebrtc's capturer takes the request.
    Fallback(CaptureRequest),
    /// The feed reads memory (VP9, or an encoder opened without the device):
    /// libwebrtc's capturer takes the request, until the feed takes GPU
    /// pictures again, when [`run`] is given the device back.
    ReadsMemory(CaptureRequest, HeldDevice),
}

/// Whether a share goes on Rift's own capture: with the switch on, in a codec the
/// GPU makes, to an encoder that takes the picture on the GPU. A screen where
/// Windows Graphics Capture would draw its border is duplicated instead
/// ([`Target::Duplicated`]).
fn takes_rifts_capture(gpu_capture: bool, codec: VideoCodec, encoder_takes_textures: bool) -> bool {
    gpu_capture && GpuCodec::for_share(codec).is_some() && encoder_takes_textures
}

/// Notes a new session opened on a quiet source, and tells the sharer when the
/// shared window is a game in exclusive full screen, which gives a session no
/// pictures ([`exclusive`]).
fn looked_at(run: &mut QuietRun, running: &Running) {
    let Target::Window(id) = running.target else {
        return;
    };
    let Run::Look { first } = run.reopened(Instant::now()) else {
        return;
    };
    let seen = exclusive::look(id);
    // Once a run, not at each new session: a still window does this all the
    // time. What the look found says why a game was or was not told.
    if first {
        log::info!(
            "capture: the shared window gave no picture for a while; in front and filling its \
             screen {}, Direct3D full screen {}, a game holds the mouse {}",
            seen.fills_front,
            seen.d3d,
            seen.mouse
        );
    }
    if run.looked(seen.game()) {
        log::warn!(
            "capture: the shared window is a game in exclusive full screen, which gives no \
             pictures; the sharer is told"
        );
        crate::api::screenshare::emit_screenshare_event(ScreenshareEvent::ExclusiveFullScreen);
    }
}

/// What a share does about a session that has gone quiet.
#[derive(Debug, PartialEq)]
enum Quiet {
    Wait,
    /// Open a new session on the same source.
    Reopen,
    /// The new one gave nothing: another in its place.
    Again,
    /// A new session gave a picture after others gave none, this long after
    /// the pictures stopped.
    Back(Duration),
    /// [`SESSIONS`] new ones gave nothing ([`SESSIONS_FIRST`] before any
    /// picture): on to libwebrtc's capturer.
    HandOver,
}

/// Watches a share's session for [`QUIET_FOR`], and then each new one for
/// [`FIRST_WITHIN`].
struct QuietWatch {
    /// When the share's first session opened: no picture since is a source
    /// silent from the start.
    began: Instant,
    /// When a new session was opened that has not yet given a picture.
    reopened: Option<Instant>,
    /// The last picture before the new sessions.
    stopped: Option<Instant>,
    /// New sessions in a row that gave nothing.
    empty: u32,
}

impl QuietWatch {
    fn new(began: Instant) -> Self {
        Self {
            began,
            reopened: None,
            stopped: None,
            empty: 0,
        }
    }

    /// `last` is when the last picture came, `began` until the first. `away`
    /// is a shared window minimised or being looked for, which gives nothing
    /// for its own reasons and is [`SharedWindow`]'s to follow.
    fn step(&mut self, now: Instant, last: Instant, away: bool) -> Quiet {
        if away {
            *self = Self::new(self.began);
            return Quiet::Wait;
        }
        if let Some(at) = self.reopened {
            if last < at {
                if now.duration_since(at) < FIRST_WITHIN {
                    return Quiet::Wait;
                }
                self.empty += 1;
                let most = if last > self.began {
                    SESSIONS
                } else {
                    SESSIONS_FIRST
                };
                if self.empty >= most {
                    return Quiet::HandOver;
                }
                self.reopened = Some(now);
                return Quiet::Again;
            }
            let empty = self.empty;
            let stopped = self.stopped;
            *self = Self::new(self.began);
            if let (true, Some(stopped)) = (empty > 0, stopped) {
                return Quiet::Back(last.duration_since(stopped));
            }
        }
        if now.duration_since(last) >= QUIET_FOR {
            self.reopened = Some(now);
            self.stopped = Some(last);
            return Quiet::Reopen;
        }
        Quiet::Wait
    }
}

/// What the frame pool's thread and the capture thread share.
struct Flow {
    /// `None` once the share is over, which ends the processing thread.
    pictures: Mutex<Option<Putter<WgcPicture>>>,
    first: Mutex<Option<UnboundedSender<Progress>>>,
    /// The item closed.
    lost: AtomicBool,
    /// A picture has come in.
    arrived: AtomicBool,
    /// When the last one came, kept or not, which [`QuietWatch`] reads.
    last: Mutex<Instant>,
    fps: Arc<AtomicU32>,
}

impl Flow {
    /// Hand a picture on, telling whoever waits for the first.
    fn deliver(&self, picture: WgcPicture) {
        if let Some(tx) = self.first.lock().unwrap().take() {
            let _ = tx.send(Progress::FirstFrame(picture.size));
        }
        self.arrived.store(true, Ordering::Relaxed);
        if let Some(pictures) = &*self.pictures.lock().unwrap() {
            // The one it replaced goes back to the pool here.
            drop(pictures.put(picture));
        }
    }
}

/// A running source of pictures, undone on drop.
enum Session {
    Wgc(WgcSession),
    Duplicated(dxgi::Duplication),
}

impl Session {
    fn show_cursor(&self, shown: bool) {
        match self {
            Session::Wgc(wgc) => {
                let _ = wgc.session.SetIsCursorCaptureEnabled(shown);
            }
            Session::Duplicated(duplication) => duplication.show_cursor(shown),
        }
    }

    /// Read the screen's light again: `target`'s screen, which for a window
    /// may have changed. A duplication reads its own.
    fn read_light(&self, target: Target) {
        if let Session::Wgc(wgc) = self {
            if let Some(monitor) = target.monitor() {
                wgc.hdr.set_light(hdr::light_of(monitor, wgc.hdr.light()));
            }
        }
    }

    /// Whether it gave up by itself: only a duplication does, as a Windows
    /// Graphics Capture session that stops just goes quiet.
    fn stopped(&self) -> bool {
        match self {
            Session::Wgc(_) => false,
            Session::Duplicated(duplication) => duplication.stopped(),
        }
    }

    /// A duplication reads the rate from the flow itself.
    fn set_rate(&self, fps: u32) {
        if let Session::Wgc(wgc) = self {
            let _ = wgc.session.SetMinUpdateInterval(update_interval(fps));
        }
    }
}

/// One running Windows Graphics Capture session, undone on drop.
struct WgcSession {
    /// Whether its screen is in HDR, read again now and then.
    hdr: Arc<hdr::WgcHdr>,
    pool: Direct3D11CaptureFramePool,
    session: GraphicsCaptureSession,
    item: GraphicsCaptureItem,
    frame_arrived: i64,
    closed: i64,
}

impl Drop for WgcSession {
    fn drop(&mut self) {
        // In the order FFmpeg's wgc_stop_capture_session takes: no more calls
        // from either event first. An event already running holds its own
        // references, and sees the pool closed as a failure it ignores.
        let _ = self.item.RemoveClosed(self.closed);
        let _ = self.pool.RemoveFrameArrived(self.frame_arrived);
        let _ = self.session.Close();
        let _ = self.pool.Close();
    }
}

/// The session's WinRT device, as the frame pool's event keeps it.
struct FreeThreaded(IDirect3DDevice);

// SAFETY: the WinRT device is only a handle on a multithread-protected D3D11
// device, and is passed to `Recreate` alone, as FFmpeg's and OBS's are.
unsafe impl Send for FreeThreaded {}

/// What a session is on.
#[derive(Clone, Copy)]
enum Target {
    Window(u64),
    Screen(HMONITOR),
    /// A screen duplicated with DXGI, where Windows Graphics Capture would
    /// draw its border (`sources::screens_on_wgc`).
    Duplicated(HMONITOR),
}

impl Target {
    /// The screen it shows on; `None` for a duplication, which reads its own.
    fn monitor(self) -> Option<HMONITOR> {
        match self {
            Target::Window(id) => Some(hdr::monitor_of_window(id)),
            Target::Screen(monitor) => Some(monitor),
            Target::Duplicated(_) => None,
        }
    }
}

fn item_for(target: Target) -> windows::core::Result<GraphicsCaptureItem> {
    let interop = factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()?;
    // SAFETY: a closed window or gone monitor only makes the call fail.
    unsafe {
        match target {
            Target::Window(id) => interop.CreateForWindow(HWND(id as isize as *mut c_void)),
            Target::Screen(monitor) | Target::Duplicated(monitor) => {
                interop.CreateForMonitor(monitor)
            }
        }
    }
}

/// The interval Windows is asked for at `fps`, in 100 ns ticks: half a picture's
/// time ([`pacer::asked_rate`]), which [`Pacer`] takes down to the rate.
fn update_interval(fps: u32) -> TimeSpan {
    TimeSpan {
        Duration: 10_000_000 / i64::from(pacer::asked_rate(fps)),
    }
}

/// `kept` is the share's HDR state, made at its first Windows Graphics Capture
/// session and taken on by each after it: a still source opens a new session
/// every few seconds, and each made its own logged the screen again and made
/// new shaders and five full-size copies at its first 16-bit picture.
fn open_session(
    device: &IDirect3DDevice,
    target: Target,
    cursor: bool,
    flow: &Arc<Flow>,
    kept: &mut Option<Arc<hdr::WgcHdr>>,
) -> windows::core::Result<Session> {
    if let Target::Duplicated(monitor) = target {
        let access: IDirect3DDxgiInterfaceAccess = device.cast()?;
        // SAFETY: the WinRT device is a handle on a D3D11 one.
        let device: ID3D11Device = unsafe { access.GetInterface()? };
        return dxgi::Duplication::open(&device, monitor, cursor, flow).map(Session::Duplicated);
    }
    let item = item_for(target)?;
    let size = item.Size()?;
    let before = kept.as_ref().and_then(|hdr| hdr.light());
    let light = target
        .monitor()
        .and_then(|monitor| hdr::light_of(monitor, before));
    let hdr = match kept {
        Some(hdr) => {
            // Logged only if it changed.
            hdr.set_light(light);
            hdr.clone()
        }
        None => {
            if light.is_some() {
                hdr::log_light(light);
            }
            let access: IDirect3DDxgiInterfaceAccess = device.cast()?;
            // SAFETY: the WinRT device is a handle on a D3D11 one.
            let hdr = Arc::new(hdr::WgcHdr::new(unsafe { access.GetInterface()? }, light));
            kept.insert(hdr).clone()
        }
    };
    let format = hdr.format();
    let pool = Direct3D11CaptureFramePool::CreateFreeThreaded(device, format, POOL_BUFFERS, size)?;
    let session = pool.CreateCaptureSession(&item)?;
    // Each of these is missing on some Windows, and a share goes on without it:
    // the cursor from Windows 10 2004, the border's switch from build 20348, the
    // rate from Windows 11.
    let _ = session.SetIsCursorCaptureEnabled(cursor);
    let _ = session.SetIsBorderRequired(false);
    #[cfg(test)]
    let interval_off = std::env::var_os("RIFT_WGC_NO_MIN_INTERVAL").is_some();
    #[cfg(not(test))]
    let interval_off = false;
    if !interval_off {
        let _ = session.SetMinUpdateInterval(update_interval(flow.fps.load(Ordering::Relaxed)));
    }

    let closed = {
        let flow = flow.clone();
        item.Closed(&TypedEventHandler::new(
            move |_: Ref<GraphicsCaptureItem>, _: Ref<windows::core::IInspectable>| {
                flow.lost.store(true, Ordering::Relaxed);
                Ok(())
            },
        ))?
    };
    let frame_arrived = {
        let flow = flow.clone();
        let device = FreeThreaded(device.clone());
        let pool_made = Mutex::new((size, format));
        let hdr = hdr.clone();
        pool.FrameArrived(&TypedEventHandler::new(
            move |pool: Ref<Direct3D11CaptureFramePool>, _: Ref<windows::core::IInspectable>| {
                // A failure here is a pool closing under a late event, or a lost
                // device the encoder reports; nothing may unwind out of a callback.
                let holder = &device;
                if let Some(pool) = pool.as_ref() {
                    let _ = picture_arrived(pool, &holder.0, &pool_made, &hdr, &flow);
                }
                Ok(())
            },
        ))?
    };
    let opened = WgcSession {
        hdr,
        pool,
        session,
        item,
        frame_arrived,
        closed,
    };
    opened.session.StartCapture()?;
    Ok(Session::Wgc(opened))
}

/// On the frame pool's thread, which must not be held up.
fn picture_arrived(
    pool: &Direct3D11CaptureFramePool,
    device: &IDirect3DDevice,
    pool_made: &Mutex<(SizeInt32, DirectXPixelFormat)>,
    hdr: &hdr::WgcHdr,
    flow: &Flow,
) -> windows::core::Result<()> {
    let frame = pool.TryGetNextFrame()?;
    #[cfg(test)]
    if silent::now() {
        return Ok(());
    }
    *flow.last.lock().unwrap() = Instant::now();
    #[cfg(test)]
    arrivals::arrived(Instant::now());
    let content = frame.ContentSize()?;
    let surface = frame.Surface()?;
    let access: IDirect3DDxgiInterfaceAccess = surface.cast()?;
    // SAFETY: the surface is a D3D11 texture on the pool's device.
    let texture: ID3D11Texture2D = unsafe { access.GetInterface()? };
    let mut desc = D3D11_TEXTURE2D_DESC::default();
    // SAFETY: `desc` is written, and nothing else is touched.
    unsafe { texture.GetDesc(&mut desc) };

    // A window resized: this picture is in the old buffers, the new size goes in
    // from the next. OBS and FFmpeg both follow the content size so. A screen
    // gone into HDR or out of it takes the other format the same way.
    {
        let mut made = pool_made.lock().unwrap();
        let (known, format) = &mut *made;
        let wanted = hdr.format();
        let resized = content.Width > 0
            && content.Height > 0
            && (content.Width != known.Width || content.Height != known.Height);
        if resized || wanted != *format {
            let size = if resized { content } else { *known };
            pool.Recreate(device, wanted, POOL_BUFFERS, size)?;
            *known = size;
            *format = wanted;
        }
    }
    let size = Size {
        width: (content.Width.max(0) as u32).min(desc.Width),
        height: (content.Height.max(0) as u32).min(desc.Height),
    };
    // What a window gives as it closes is no picture of anything, as libwebrtc's
    // capturer gave too (`capture::Signals`).
    if size.width < 2 || size.height < 2 {
        return Ok(());
    }
    if desc.Format == hdr::HDR_FORMAT {
        // Drawn into eight bits, and the frame goes back to the pool at once.
        // With every copy still out, this picture is left for the next.
        if let Some(copy) = hdr.bring_down(&texture, &desc) {
            flow.deliver(WgcPicture::copied(copy, size));
        }
        let _ = frame.Close();
        return Ok(());
    }
    flow.deliver(WgcPicture {
        held: Held::Frame(frame),
        texture,
        size,
    });
    Ok(())
}

/// The adapter of `vendor`, the encoder's (`encoder::takes_textures`), which
/// needs its pictures there whichever GPU draws the screen: Windows Graphics
/// Capture crosses between GPUs itself. Found by its vendor and never by its
/// place in the list, which moved while CS2 ran (Nov 1 2026). A test build
/// takes another vendor from `RIFT_WGC_VENDOR` (hex), to see a mismatch fall back.
fn adapter_of(vendor: u32) -> Option<IDXGIAdapter1> {
    #[cfg(test)]
    let vendor = std::env::var("RIFT_WGC_VENDOR")
        .ok()
        .and_then(|v| u32::from_str_radix(v.trim_start_matches("0x"), 16).ok())
        .unwrap_or(vendor);
    // SAFETY: plain DXGI calls with no pointers kept.
    unsafe {
        let factory: IDXGIFactory1 = CreateDXGIFactory1().ok()?;
        (0..)
            .map_while(|at| factory.EnumAdapters1(at).ok())
            .find(|adapter| {
                adapter.GetDesc1().is_ok_and(|desc| {
                    desc.VendorId == vendor && desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32 == 0
                })
            })
    }
}

/// Test builds only: `RIFT_D3D11_DEBUG=1` opens the device under the D3D
/// debug layer (Windows' Graphics Tools), and the share's end logs what it
/// said about the capture and the converter. The app never asks for it.
#[cfg(test)]
mod debug_layer {
    use windows::core::Interface;
    use windows::Win32::Graphics::Direct3D11::{
        ID3D11Device, ID3D11InfoQueue, D3D11_CREATE_DEVICE_DEBUG, D3D11_CREATE_DEVICE_FLAG,
        D3D11_MESSAGE, D3D11_MESSAGE_SEVERITY_CORRUPTION, D3D11_MESSAGE_SEVERITY_ERROR,
        D3D11_MESSAGE_SEVERITY_WARNING,
    };

    fn wanted() -> bool {
        std::env::var("RIFT_D3D11_DEBUG").is_ok_and(|v| v == "1")
    }

    pub(super) fn flag() -> D3D11_CREATE_DEVICE_FLAG {
        if wanted() {
            D3D11_CREATE_DEVICE_DEBUG
        } else {
            D3D11_CREATE_DEVICE_FLAG(0)
        }
    }

    /// Reads the share's device while it is still held, before the encoder's
    /// last reference goes.
    pub(super) fn report() {
        if !wanted() {
            return;
        }
        let device: Option<ID3D11Device> = super::share_device();
        let Some(Ok(queue)) = device.map(|d| d.cast::<ID3D11InfoQueue>()) else {
            log::info!("capture: debug layer: no info queue");
            return;
        };
        let (mut corruption, mut errors, mut warnings, mut other) = (0, 0, 0, 0);
        // SAFETY: each message is read into a buffer of the length the queue
        // asked for, aligned for `D3D11_MESSAGE`, and read only while it lives.
        unsafe {
            let stored = queue.GetNumStoredMessages();
            for i in 0..stored {
                let mut len = 0;
                if queue.GetMessage(i, None, &mut len).is_err() || len == 0 {
                    continue;
                }
                let mut buf = vec![0u64; len.div_ceil(8)];
                let message = buf.as_mut_ptr().cast::<D3D11_MESSAGE>();
                if queue.GetMessage(i, Some(message), &mut len).is_err() {
                    continue;
                }
                let m = &*message;
                let shown = match m.Severity {
                    D3D11_MESSAGE_SEVERITY_CORRUPTION => {
                        corruption += 1;
                        corruption <= 10
                    }
                    D3D11_MESSAGE_SEVERITY_ERROR => {
                        errors += 1;
                        errors <= 10
                    }
                    D3D11_MESSAGE_SEVERITY_WARNING => {
                        warnings += 1;
                        warnings <= 10
                    }
                    _ => {
                        other += 1;
                        false
                    }
                };
                if shown {
                    let text = std::slice::from_raw_parts(
                        m.pDescription.cast::<u8>(),
                        m.DescriptionByteLength.saturating_sub(1),
                    );
                    log::info!(
                        "capture: debug layer {:?}: {}",
                        m.Severity,
                        String::from_utf8_lossy(text)
                    );
                }
            }
            log::info!(
                "capture: debug layer: {stored} messages | corruption {corruption} | errors \
                 {errors} | warnings {warnings} | other {other}"
            );
        }
    }
}

#[cfg(not(test))]
mod debug_layer {
    use windows::Win32::Graphics::Direct3D11::D3D11_CREATE_DEVICE_FLAG;

    pub(super) fn flag() -> D3D11_CREATE_DEVICE_FLAG {
        D3D11_CREATE_DEVICE_FLAG(0)
    }

    pub(super) fn report() {}
}

fn open_device(vendor: u32) -> windows::core::Result<(ID3D11Device, IDirect3DDevice)> {
    let adapter = adapter_of(vendor).ok_or(windows::core::Error::from_hresult(
        windows::Win32::Foundation::E_FAIL,
    ))?;
    let mut device = None;
    // SAFETY: `device` is written and read here only.
    unsafe {
        D3D11CreateDevice(
            &adapter,
            D3D_DRIVER_TYPE_UNKNOWN,
            HMODULE::default(),
            D3D11_CREATE_DEVICE_BGRA_SUPPORT | debug_layer::flag(),
            None::<&[D3D_FEATURE_LEVEL]>,
            D3D11_SDK_VERSION,
            Some(&mut device),
            None,
            None,
        )?;
    }
    let device: ID3D11Device = device.ok_or(windows::core::Error::from_hresult(
        windows::Win32::Foundation::E_FAIL,
    ))?;
    // The frame pool's thread and `gpu-encoder` both use it.
    let multithread: ID3D10Multithread = device.cast()?;
    // SAFETY: both calls on a live device.
    let winrt = unsafe {
        let _ = multithread.SetMultithreadProtected(true);
        let dxgi: IDXGIDevice = device.cast()?;
        CreateDirect3D11DeviceFromDXGIDevice(&dxgi)?
    };
    #[cfg(test)]
    counts::DEVICES.fetch_add(1, Ordering::Relaxed);
    Ok((device, winrt.cast()?))
}

/// WinRT on this thread, and the capture library kept loaded for good.
fn hold_winrt() {
    static LOADED: OnceLock<()> = OnceLock::new();
    LOADED.get_or_init(|| {
        // SAFETY: a system library, never freed; FFmpeg's comment on this one:
        // "letting it get auto-freed during RoUninit causes crashes".
        let _ = unsafe {
            LoadLibraryExW(
                &HSTRING::from("graphicscapture.dll"),
                None,
                LOAD_LIBRARY_SEARCH_SYSTEM32,
            )
        };
    });
    // SAFETY: joins the process's multithreaded apartment, or finds this thread
    // already in one; never left, which is what keeps WinRT up as a session closes.
    let _ = unsafe { RoInitialize(RO_INIT_MULTITHREADED) };
}

/// The monitor behind a screen's id in libwebrtc's list, which is its place among
/// the display devices (`GetHmonitorFromDeviceIndex` in libwebrtc).
fn monitor_of(id: u64) -> Option<HMONITOR> {
    let mut device = DISPLAY_DEVICEW {
        cb: std::mem::size_of::<DISPLAY_DEVICEW>() as u32,
        ..Default::default()
    };
    // SAFETY: `device` is the size it says.
    unsafe { EnumDisplayDevicesW(None, id as u32, &mut device, 0) }
        .as_bool()
        .then_some(())?;

    struct Search {
        name: [u16; 32],
        found: Option<HMONITOR>,
    }
    unsafe extern "system" fn look(
        monitor: HMONITOR,
        _: HDC,
        _: *mut RECT,
        search: LPARAM,
    ) -> BOOL {
        let search = &mut *(search.0 as *mut Search);
        let mut info = MONITORINFOEXW {
            monitorInfo: MONITORINFO {
                cbSize: std::mem::size_of::<MONITORINFOEXW>() as u32,
                ..Default::default()
            },
            ..Default::default()
        };
        if GetMonitorInfoW(monitor, &mut info.monitorInfo).as_bool() && info.szDevice == search.name
        {
            search.found = Some(monitor);
            return false.into();
        }
        true.into()
    }
    let mut search = Search {
        name: device.DeviceName,
        found: None,
    };
    // SAFETY: `search` outlives the call, which runs `look` only within it.
    let _ = unsafe {
        EnumDisplayMonitors(
            None,
            None,
            Some(look),
            LPARAM(&mut search as *mut Search as isize),
        )
    };
    search.found
}

/// The session a share runs on, as [`SharedWindow`] takes it again when a game
/// swaps its window, and [`QuietWatch`] when it goes quiet.
struct Running<'a> {
    /// `None` for a duplicated screen, whose list nothing reads again.
    capturer: Option<&'a DesktopCapturer>,
    device: &'a IDirect3DDevice,
    cursor: bool,
    flow: &'a Arc<Flow>,
    target: Target,
    session: Option<Session>,
    /// The HDR state its Windows Graphics Capture sessions share.
    hdr: Option<Arc<hdr::WgcHdr>>,
}

impl Running<'_> {
    /// A new session on what is shared now. The old one closes first, so the
    /// two never both give pictures.
    fn reopen(&mut self) {
        self.session = None;
        match open_session(
            self.device,
            self.target,
            self.cursor,
            self.flow,
            &mut self.hdr,
        ) {
            Ok(session) => self.session = Some(session),
            Err(e) => log::warn!("capture: a new session did not open: {e}"),
        }
    }
}

impl Recapture for Running<'_> {
    fn listed(&self) -> Vec<Source> {
        self.capturer
            .map(DesktopCapturer::get_source_list)
            .unwrap_or_default()
    }

    fn capture(&mut self, source: Source) {
        self.target = Target::Window(source.id());
        self.session = None;
        #[cfg(test)]
        let opened = if hooks::refuse_window() {
            Err(windows::core::Error::new(
                windows::Win32::Foundation::E_INVALIDARG,
                "a test refused it",
            ))
        } else {
            open_session(
                self.device,
                self.target,
                self.cursor,
                self.flow,
                &mut self.hdr,
            )
        };
        #[cfg(not(test))]
        let opened = open_session(
            self.device,
            self.target,
            self.cursor,
            self.flow,
            &mut self.hdr,
        );
        match opened {
            Ok(session) => self.session = Some(session),
            Err(e) => {
                // Told as libwebrtc's capturer tells a failed start, so the window
                // is looked for and tried again: one just opened may not open yet.
                log::warn!("capture: the window's new session did not open: {e}");
                self.flow.lost.store(true, Ordering::Relaxed);
            }
        }
    }
}

/// Runs the share on Rift's own capture until a stop, the source's end, or a feed
/// that needs pictures in memory, which hands over to libwebrtc's capturer.
/// `held` is the device of a share coming back from there, opened on again.
pub(super) fn run(
    mut request: CaptureRequest,
    held: Option<HeldDevice>,
    fps: &Arc<AtomicU32>,
    progress: &UnboundedSender<Progress>,
    slot: &capture::VideoSlot,
    command_rx: &mpsc::Receiver<Command>,
) -> Handoff {
    // Asked only with the switch on: the answer opens an encoder to find out.
    let vendor = request.gpu_capture.then(encoder::takes_textures).flatten();
    let takes = takes_rifts_capture(request.gpu_capture, request.codec, vendor.is_some());
    let Some(vendor) = vendor.filter(|_| takes) else {
        log::info!(
            "capture: GPU capture {}; libwebrtc's capturer",
            if request.gpu_capture {
                "does not fit this share"
            } else {
                "is off"
            }
        );
        return Handoff::Fallback(request);
    };
    // Back on the device the share's encoder opened on: a new one would be
    // another the encoder cannot read textures from.
    let (device, winrt_device) = match &held {
        Some(held) => {
            if let Some(e) = held.removed() {
                log::warn!("capture: the GPU device was removed ({e}); libwebrtc's capturer");
                return Handoff::Fallback(request);
            }
            (held.device.clone(), held.winrt.clone())
        }
        None => match open_device(vendor) {
            Ok(devices) => devices,
            Err(e) => {
                log::info!("capture: no D3D11 device for GPU capture ({e}); libwebrtc's capturer");
                return Handoff::Fallback(request);
            }
        },
    };
    hold_winrt();
    let _timer = capture::TimerResolutionGuard::new();

    // The list is still libwebrtc's, so a share and its picker agree on ids.
    let Some(capturer) = DesktopCapturer::new(sources::options(request.source_type)) else {
        return Handoff::Fallback(request);
    };
    let source = match capture::find_source(&capturer, &request, progress, command_rx) {
        Ok(Some(source)) => source,
        Ok(None) => return Handoff::Done,
        Err(reason) => {
            // Coming back mid-share, nobody waits on `progress`: the share ends.
            capture::fail(progress, reason);
            return Handoff::Done;
        }
    };
    log::info!("capture: source {}", source.title());
    let is_window = request.source_type == DesktopCaptureSourceType::Window;
    let target = if is_window {
        Some(Target::Window(source.id()))
    } else if sources::screens_on_wgc() {
        monitor_of(source.id()).map(Target::Screen)
    } else {
        monitor_of(source.id()).map(Target::Duplicated)
    };
    let Some(target) = target else {
        log::info!("capture: no monitor for that screen; libwebrtc's capturer");
        return Handoff::Fallback(request);
    };
    // libwebrtc's DXGI capturer holds every output duplicated while it lives,
    // and an output is duplicated once per process: it goes before Rift's
    // duplication opens.
    let capturer = (!matches!(target, Target::Duplicated(_))).then_some(capturer);

    let held = held.unwrap_or_else(|| HeldDevice::share(device, winrt_device.clone()));
    let (put, pictures) = latest::channel::<WgcPicture>();
    let flow = Arc::new(Flow {
        pictures: Mutex::new(Some(put)),
        first: Mutex::new(Some(progress.clone())),
        lost: AtomicBool::new(false),
        arrived: AtomicBool::new(false),
        last: Mutex::new(Instant::now()),
        fps: fps.clone(),
    });
    let mut gate = (request.capture_cursor && request.cursor_off_in_games && !is_window)
        .then(|| CursorGate::new(game_mouse::cursor_out_of_sight(), Instant::now()));
    let cursor = request.capture_cursor && gate.as_ref().is_none_or(CursorGate::shown);
    let mut hdr = None;
    let session = match open_session(&winrt_device, target, cursor, &flow, &mut hdr) {
        Ok(session) => session,
        Err(e) => {
            log::warn!("capture: Rift's capture did not open ({e}); libwebrtc's capturer");
            return Handoff::Fallback(request);
        }
    };
    log::info!(
        "capture: on Rift's {}",
        match target {
            Target::Duplicated(_) => "DXGI duplication",
            _ => "Windows Graphics Capture session",
        }
    );
    #[cfg(test)]
    counts::SESSIONS.fetch_add(1, Ordering::Relaxed);
    let wants_memory = Arc::new(AtomicBool::new(false));
    let processing = slot.clone();
    let told = wants_memory.clone();
    let _processing = thread::Builder::new()
        .name("share-frames".to_string())
        .spawn({
            let fps = fps.clone();
            move || {
                super::priority::raise_this_thread();
                process(pictures, processing, told, fps)
            }
        })
        .expect("no processing thread");

    let mut running = Running {
        capturer: capturer.as_ref(),
        device: &winrt_device,
        cursor,
        flow: &flow,
        target,
        session: Some(session),
        hdr,
    };
    let mut window = is_window.then(|| SharedWindow::new(source.id(), source.title()));
    let mut rate = fps.load(Ordering::Relaxed);
    let mut quiet = QuietWatch::new(*flow.last.lock().unwrap());
    let mut reopens = 0u32;
    let mut run = QuietRun::new();
    let mut light_read = Instant::now();
    let ending = loop {
        match command_rx.recv_timeout(POLL) {
            Ok(Command::Terminate) | Err(RecvTimeoutError::Disconnected) => break Ending::Done,
            Err(RecvTimeoutError::Timeout) => {}
        }
        if wants_memory.load(Ordering::Relaxed) {
            log::info!("capture: this feed reads memory; on to libwebrtc's capturer");
            break Ending::ReadsMemory;
        }
        // A reset that removes the device leaves no session here a picture to
        // give, new ones too; libwebrtc's capturer makes devices of its own.
        if let Some(e) = held.removed() {
            log::warn!("capture: the GPU device was removed ({e}); libwebrtc's capturer");
            break Ending::Fallback;
        }
        // Its thread logged why. A new one would fail the same way, and the
        // stamps it left kept the quiet watch from ever seeing it stop.
        if running.session.as_ref().is_some_and(Session::stopped) {
            log::info!("capture: the duplication stopped; libwebrtc's capturer");
            #[cfg(test)]
            counts::HANDOVERS.fetch_add(1, Ordering::Relaxed);
            break Ending::Fallback;
        }
        let ended = match window.as_mut() {
            Some(window) => window.ended(
                &flow.lost,
                &flow.arrived,
                &mut running,
                request.on_paused.as_deref(),
            ),
            None => flow.lost.load(Ordering::Relaxed),
        };
        if ended {
            log::info!("capture: source closed, ending the share");
            #[cfg(test)]
            counts::CLOSED.fetch_add(1, Ordering::Relaxed);
            crate::api::screenshare::emit_screenshare_event(ScreenshareEvent::SourceClosed);
            break Ending::Done;
        }
        // A running session takes the cursor in or out as it goes.
        if let Some(shown) = gate
            .as_mut()
            .and_then(|gate| gate.step(Instant::now(), game_mouse::cursor_out_of_sight))
        {
            running.cursor = shown;
            if let Some(session) = &running.session {
                session.show_cursor(shown);
            }
        }
        if light_read.elapsed() >= LIGHT_EVERY {
            light_read = Instant::now();
            if let Some(session) = &running.session {
                session.read_light(running.target);
            }
        }
        let now = fps.load(Ordering::Relaxed);
        if now != rate {
            log::info!("capture: now {now} fps");
            rate = now;
            if let Some(session) = &running.session {
                session.set_rate(now);
            }
        }
        let away = window.as_ref().is_some_and(SharedWindow::away);
        let last = *flow.last.lock().unwrap();
        match quiet.step(Instant::now(), last, away) {
            Quiet::Wait => {}
            Quiet::Reopen => {
                reopens += 1;
                #[cfg(test)]
                counts::REOPENS.fetch_add(1, Ordering::Relaxed);
                running.reopen();
                looked_at(&mut run, &running);
            }
            Quiet::Again => {
                log::info!(
                    "capture: a new session gave no picture in {} s; another",
                    FIRST_WITHIN.as_secs()
                );
                reopens += 1;
                #[cfg(test)]
                counts::REOPENS.fetch_add(1, Ordering::Relaxed);
                running.reopen();
                looked_at(&mut run, &running);
            }
            Quiet::Back(after) => {
                log::info!(
                    "capture: pictures again, {} ms after they stopped",
                    after.as_millis()
                );
                #[cfg(test)]
                counts::BACK.fetch_add(1, Ordering::Relaxed);
            }
            Quiet::HandOver => {
                log::info!("capture: the new sessions gave no picture; libwebrtc's capturer");
                #[cfg(test)]
                counts::HANDOVERS.fetch_add(1, Ordering::Relaxed);
                break Ending::Fallback;
            }
        }
    };
    if reopens > 0 {
        log::info!("capture: {reopens} new sessions on a quiet source");
    }
    // Libwebrtc's capturer goes on with what is shown now: the dialog's choice
    // may be a window the game has since swapped for another.
    let now_on = match running.target {
        Target::Window(id) => id,
        Target::Screen(_) | Target::Duplicated(_) => source.id(),
    };
    // The session first, then the mailbox, which ends the processing thread.
    drop(running);
    flow.pictures.lock().unwrap().take();
    drop(capturer);
    debug_layer::report();
    log::info!("capture: thread exiting");
    if ending == Ending::Done {
        return Handoff::Done;
    }
    request.following = Some(sources::Listed {
        id: now_on,
        title: source.title(),
        minimised: false,
    });
    match ending {
        Ending::ReadsMemory => Handoff::ReadsMemory(request, held),
        _ => Handoff::Fallback(request),
    }
}

/// Why a share on Rift's session stopped there.
#[derive(PartialEq)]
enum Ending {
    /// A stop, or the source's end.
    Done,
    /// For good: a device removed, or a source sessions gave nothing of.
    Fallback,
    /// For now: the feed reads memory ([`Handoff::ReadsMemory`]).
    ReadsMemory,
}

/// The processing thread: each picture to its feed, at the share's rate. The
/// newest is kept until a GPU feed has taken it: the first comes before any feed,
/// the rate gate can leave one out, and on a still screen nothing newer comes to
/// take its place.
///
/// Windows is asked for twice the rate ([`pacer::asked_rate`]), and a picture
/// that comes too early waits here for its turn, or for a newer one
/// ([`Pacer::hold`]). Until Nov 11 2026 it was dropped as it arrived, on the
/// frame pool's thread, and when the screen then stood still viewers were left
/// with the picture before it: the last change of a scroll or a drag never
/// reached them until something else moved.
fn process(
    pictures: Taker<WgcPicture>,
    slot: capture::VideoSlot,
    wants_memory: Arc<AtomicBool>,
    fps: Arc<AtomicU32>,
) {
    let mut newest: Option<Arc<WgcPicture>> = None;
    let mut taken: Weak<GpuFeed> = Weak::new();
    let mut pacer = Pacer::new();
    let rate = || fps.load(Ordering::Relaxed);
    #[cfg(test)]
    let mut counted: Weak<GpuFeed> = Weak::new();
    loop {
        match pictures.take_timeout(QUIET) {
            Some(picture) => {
                // The older one goes back first, so the pool is short one the less.
                drop(newest.take());
                let Some(picture) = pacer.hold(&pictures, picture, &rate) else {
                    break;
                };
                #[cfg(test)]
                arrivals::kept();
                taken = Weak::new();
                newest = Some(Arc::new(picture));
            }
            None if pictures.closed() => break,
            None => {}
        }
        let Some(picture) = &newest else { continue };
        let Some((feed, target)) = slot.feed(picture.size()) else {
            continue;
        };
        match feed {
            Feed::Gpu(gpu) if gpu.takes_gpu_picture() => {
                if Weak::ptr_eq(&taken, &Arc::downgrade(&gpu)) {
                    // Nothing new for it, and none may come: a GPU that is gone
                    // gives no picture to find its encoder failed on repeating
                    // the last.
                    gpu.failed();
                } else if gpu.send(Picture::Wgc(picture.clone()), target, now_us()) {
                    taken = Arc::downgrade(&gpu);
                    #[cfg(test)]
                    if !Weak::ptr_eq(&counted, &taken) {
                        counted = taken.clone();
                        counts::TEXTURE_FEEDS.fetch_add(1, Ordering::Relaxed);
                    }
                }
            }
            // VP9 after a fall back, or an encoder opened without the device.
            _ => {
                wants_memory.store(true, Ordering::Relaxed);
                return;
            }
        }
    }
}

/// Test builds only: what this module opened and heard, for the live tests.
#[cfg(test)]
pub(super) mod counts {
    use std::sync::atomic::AtomicU32;

    /// D3D11 devices opened for a share.
    pub(in super::super) static DEVICES: AtomicU32 = AtomicU32::new(0);
    /// Shares that ran on Rift's own session.
    pub(in super::super) static SESSIONS: AtomicU32 = AtomicU32::new(0);
    /// Encoders handed a picture on the GPU, each counted once: one opened on
    /// the share's device, which FFmpeg's AMF logs as "AMF via D3D11.".
    pub(in super::super) static TEXTURE_FEEDS: AtomicU32 = AtomicU32::new(0);
    /// Windows 10 screens duplicated on the share's device.
    pub(in super::super) static DUPLICATIONS: AtomicU32 = AtomicU32::new(0);
    /// Cursors drawn into a duplicated screen's pictures.
    pub(in super::super) static CURSORS_DRAWN: AtomicU32 = AtomicU32::new(0);
    /// Shared windows heard closing.
    pub(in super::super) static CLOSED: AtomicU32 = AtomicU32::new(0);
    /// New sessions opened on a quiet source.
    pub(in super::super) static REOPENS: AtomicU32 = AtomicU32::new(0);
    /// New sessions that gave a picture after others gave none.
    pub(in super::super) static BACK: AtomicU32 = AtomicU32::new(0);
    /// Shares handed to libwebrtc's capturer after new sessions gave nothing.
    pub(in super::super) static HANDOVERS: AtomicU32 = AtomicU32::new(0);
}

/// Test builds only: ways for a live test to make Windows refuse.
#[cfg(test)]
pub(super) mod hooks {
    use std::sync::atomic::{AtomicU32, Ordering};

    /// How many windows a share follows to are refused their first session, as
    /// one may be that has only just opened.
    pub(in super::super) static REFUSE_WINDOWS: AtomicU32 = AtomicU32::new(0);

    /// How many pictures a duplication gives before its thread stops, as one
    /// does when its screen goes or turns.
    pub(in super::super) static STOP_DUPLICATING_AFTER: AtomicU32 = AtomicU32::new(u32::MAX);

    pub(super) fn refuse_window() -> bool {
        let left = REFUSE_WINDOWS.load(Ordering::Relaxed);
        left > 0
            && REFUSE_WINDOWS
                .compare_exchange(left, left - 1, Ordering::Relaxed, Ordering::Relaxed)
                .is_ok()
    }
}

/// Test builds only: `RIFT_WGC_SILENT_AFTER=<n>` drops every picture after the
/// n-th of the process, a new session's too, as a session a driver reset left
/// behind gave none (Nov 2 2026). With `RIFT_WGC_SILENT_FOR=<ms>` the pictures
/// come again that long after, as once a reset has settled. The app never asks
/// for either.
#[cfg(test)]
mod silent {
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::sync::OnceLock;
    use std::time::{Duration, Instant};

    static SEEN: AtomicU64 = AtomicU64::new(0);

    fn read<T: std::str::FromStr>(name: &str) -> Option<T> {
        std::env::var(name).ok().and_then(|n| n.parse().ok())
    }

    pub(super) fn now() -> bool {
        static AFTER: OnceLock<Option<u64>> = OnceLock::new();
        static FOR: OnceLock<Option<u64>> = OnceLock::new();
        static BEGAN: OnceLock<Instant> = OnceLock::new();
        let Some(after) = *AFTER.get_or_init(|| read("RIFT_WGC_SILENT_AFTER")) else {
            return false;
        };
        if SEEN.fetch_add(1, Ordering::Relaxed) < after {
            return false;
        }
        let began = *BEGAN.get_or_init(Instant::now);
        FOR.get_or_init(|| read("RIFT_WGC_SILENT_FOR"))
            .is_none_or(|ms| began.elapsed() < Duration::from_millis(ms))
    }
}

/// Test builds only: how often Windows hands a picture over, how many go on,
/// and the gaps between arrivals, for the bench's log.
#[cfg(test)]
pub(super) mod arrivals {
    use std::sync::atomic::{AtomicU64, Ordering};
    use std::sync::Mutex;
    use std::time::Instant;

    /// Gap upper bounds in ms; the last bucket is everything longer.
    const EDGES: [f64; 8] = [3.0, 5.0, 7.0, 9.5, 13.0, 18.0, 23.0, 35.0];
    static ARRIVED: AtomicU64 = AtomicU64::new(0);
    static KEPT: AtomicU64 = AtomicU64::new(0);
    static GAPS: [AtomicU64; 9] = [const { AtomicU64::new(0) }; 9];
    static LAST: Mutex<Option<Instant>> = Mutex::new(None);

    pub(in super::super) fn arrived(now: Instant) {
        ARRIVED.fetch_add(1, Ordering::Relaxed);
        let mut last = LAST.lock().unwrap();
        if let Some(prev) = last.replace(now) {
            let ms = now.duration_since(prev).as_secs_f64() * 1000.0;
            let i = EDGES.iter().position(|&e| ms < e).unwrap_or(EDGES.len());
            GAPS[i].fetch_add(1, Ordering::Relaxed);
        }
    }

    pub(in super::super) fn kept() {
        KEPT.fetch_add(1, Ordering::Relaxed);
    }

    /// Since the last call: arrived, kept, and the gap counts by bucket.
    pub(in super::super) fn take() -> String {
        let gaps: Vec<String> = GAPS
            .iter()
            .enumerate()
            .map(|(i, g)| {
                let label = if i < EDGES.len() {
                    format!("<{}", EDGES[i])
                } else {
                    format!(">={}", EDGES[EDGES.len() - 1])
                };
                format!("{label}:{}", g.swap(0, Ordering::Relaxed))
            })
            .collect();
        format!(
            "arrived {} kept {} | gaps ms {}",
            ARRIVED.swap(0, Ordering::Relaxed),
            KEPT.swap(0, Ordering::Relaxed),
            gaps.join(" ")
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_switch_keeps_a_share_out() {
        assert!(!takes_rifts_capture(false, VideoCodec::H264, true));
        assert!(takes_rifts_capture(true, VideoCodec::H264, true));
    }

    #[test]
    fn vp9_and_an_encoder_taking_memory_stay_on_libwebrtc() {
        assert!(!takes_rifts_capture(true, VideoCodec::VP9, true));
        assert!(!takes_rifts_capture(true, VideoCodec::H264, false));
    }

    /// A share that began just before a picture at `start`.
    fn after_a_picture(start: Instant) -> QuietWatch {
        QuietWatch::new(start - Duration::from_millis(1))
    }

    #[test]
    fn a_source_silent_from_the_start_is_handed_over_before_the_share_gives_up() {
        let start = Instant::now();
        let mut watch = QuietWatch::new(start);
        let mut now = start;
        let handed = loop {
            now += Duration::from_millis(50);
            if watch.step(now, start, false) == Quiet::HandOver {
                break now - start;
            }
            assert!(now - start < Duration::from_secs(20), "never handed over");
        };
        assert_eq!(handed, Duration::from_secs(4));
        // Opening the encoder again and libwebrtc's first picture need time too.
        assert!(handed + Duration::from_secs(5) <= super::super::session::FIRST_FRAME_TIMEOUT);
    }

    #[test]
    fn a_quiet_source_gets_a_new_session_and_waits_for_it() {
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let mut watch = after_a_picture(start);
        assert_eq!(watch.step(at(1_900), start, false), Quiet::Wait);
        assert_eq!(watch.step(at(2_000), start, false), Quiet::Reopen);
        // The new session's first picture: quiet again only from it.
        assert_eq!(watch.step(at(2_100), start, false), Quiet::Wait);
        assert_eq!(watch.step(at(2_200), at(2_050), false), Quiet::Wait);
        assert_eq!(watch.step(at(4_000), at(2_050), false), Quiet::Wait);
        assert_eq!(watch.step(at(4_050), at(2_050), false), Quiet::Reopen);
    }

    #[test]
    fn new_sessions_that_give_nothing_hand_the_share_over() {
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let mut watch = after_a_picture(start);
        assert_eq!(watch.step(at(2_000), start, false), Quiet::Reopen);
        assert_eq!(watch.step(at(3_900), start, false), Quiet::Wait);
        for n in 1..SESSIONS {
            let tried = 2_000 + 2_000 * u64::from(n);
            assert_eq!(watch.step(at(tried), start, false), Quiet::Again);
            assert_eq!(watch.step(at(tried + 1_900), start, false), Quiet::Wait);
        }
        let last = 2_000 + 2_000 * u64::from(SESSIONS);
        assert_eq!(watch.step(at(last), start, false), Quiet::HandOver);
    }

    #[test]
    fn pictures_again_from_a_later_session_keep_the_share() {
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let mut watch = after_a_picture(start);
        assert_eq!(watch.step(at(2_000), start, false), Quiet::Reopen);
        assert_eq!(watch.step(at(4_000), start, false), Quiet::Again);
        assert_eq!(watch.step(at(6_000), start, false), Quiet::Again);
        // The third gives a picture: back, timed from the last before.
        assert_eq!(
            watch.step(at(6_600), at(6_500), false),
            Quiet::Back(Duration::from_millis(6_500))
        );
        // And starts afresh: a quiet spell later is one new session again.
        assert_eq!(watch.step(at(8_500), at(6_500), false), Quiet::Reopen);
        assert_eq!(watch.step(at(8_600), at(8_550), false), Quiet::Wait);
    }

    #[test]
    fn a_window_away_is_left_to_be_followed() {
        let start = Instant::now();
        let at = |ms| start + Duration::from_millis(ms);
        let mut watch = after_a_picture(start);
        assert_eq!(watch.step(at(2_000), start, false), Quiet::Reopen);
        // Minimised while the new session waited: no hand over, however long.
        assert_eq!(watch.step(at(9_000), start, true), Quiet::Wait);
        // Back, and still quiet: a new session again, not a hand over.
        assert_eq!(watch.step(at(9_050), start, false), Quiet::Reopen);
    }
}
