//! One `desktop` cfg instead of `any(windows, linux, macos)` on every item,
//! and one `gpu_encoder` where Rift encodes on the GPU (the same three systems).
//!
//! libwebrtc's desktop capturer exists on exactly those three targets, and so
//! does everything in this crate that touches LiveKit (see Cargo.toml). The
//! bridge functions exist everywhere; what sits behind them is `cfg(desktop)`.
fn main() {
    println!("cargo:rustc-check-cfg=cfg(desktop)");
    println!("cargo:rustc-check-cfg=cfg(gpu_encoder)");
    let os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    if matches!(os.as_str(), "windows" | "linux" | "macos") {
        println!("cargo:rustc-cfg=desktop");
    }
    // Where Rift encodes a share's H264 on the GPU itself and hands LiveKit
    // the frames (`src/screenshare/encoder/`): through FFmpeg on Windows and
    // Linux, through VideoToolbox on the Mac.
    if matches!(os.as_str(), "windows" | "linux" | "macos") {
        println!("cargo:rustc-cfg=gpu_encoder");
    }
    // The Mac's VideoToolbox encoder and ScreenCaptureKit stream are C and
    // Objective-C (`native/mac_share`), built in here so the system's own
    // headers check them; the logic around them is Rust.
    if os == "macos" {
        build_mac_share();
    }

    // libwebrtc m150 reaches the XDG desktop portal over GDBus, so the
    // prebuilt archive now carries undefined glib symbols. webrtc-sys probes
    // those libraries with `cargo_metadata(false)` — it takes their headers
    // and deliberately emits no link flags — on the assumption that whatever
    // links the final binary is a GTK app that already has them. The Flutter
    // bundle is; a `cargo test` binary is not, and links with nothing.
    if os == "linux" {
        for lib in ["glib-2.0", "gobject-2.0", "gio-2.0"] {
            println!("cargo:rustc-link-lib=dylib={lib}");
        }
    }
    // The noise filter, mic volume and call clips' tap (native/noise_filter,
    // native/call_clip): built into the runner on Linux and Windows, and into
    // this library on the Mac, which the app links whole, since Xcode cannot
    // be given RNNoise's sources and flags without editing its project. The
    // runner puts them on (rift_audio_processing_install).
    if os == "macos" {
        build_mac_audio_processing();
        build_mac_av();
        build_mac_share_sound();
        build_mac_picker();
    }
    println!("cargo:rerun-if-changed=build.rs");
}

/// RNNoise, then the filter's and the clip ring's shared cores with their
/// Mac glue to flutter_webrtc's AudioManager (`*_mac.mm`). The same sources
/// and RNNoise flags as `native/noise_filter/CMakeLists.txt`.
fn build_mac_audio_processing() {
    use std::path::PathBuf;

    let crate_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let repo = crate_dir.parent().expect("rust/ sits in the repository");
    let rnnoise = repo.join("third_party/rnnoise");
    let native = repo.join("native");

    let rnnoise_sources = [
        "celt_lpc",
        "denoise",
        "kiss_fft",
        "nnet",
        "nnet_default",
        "parse_lpcnet_weights",
        "pitch",
        "rnn",
        "rnnoise_data",
        "rnnoise_tables",
    ];
    let mut c = cc::Build::new();
    c.include(rnnoise.join("include"))
        .include(rnnoise.join("src"))
        // The weights are downloaded, not built in, and the model's float
        // copies of them are for debugging (third_party/rnnoise/RIFT_PATCHES.md).
        .define("DISABLE_DEBUG_FLOAT", None)
        .define("USE_WEIGHTS_FILE", None)
        .opt_level(2)
        .warnings(false);
    for source in rnnoise_sources {
        c.file(rnnoise.join("src").join(format!("{source}.c")));
    }
    c.compile("rift_rnnoise");

    let sources = [
        "noise_filter/noise_core.cc",
        "noise_filter/limiter.cc",
        "noise_filter/rate_converter.cc",
        "noise_filter/noise_filter_mac.mm",
        "call_clip/call_clip_core.cc",
        "call_clip/clip_store.cc",
        "call_clip/call_clip_mac.mm",
    ];
    let mut cpp = cc::Build::new();
    cpp.cpp(true)
        .std("c++17")
        .include(rnnoise.join("include"))
        // The Objective-C++ glue holds Objective-C objects under ARC.
        .flag("-fobjc-arc")
        .opt_level(2);
    for source in sources {
        cpp.file(native.join(source));
    }
    cpp.compile("rift_audio_processing");

    for dir in [
        rnnoise.join("include"),
        rnnoise.join("src"),
        native.join("noise_filter"),
        native.join("call_clip"),
    ] {
        println!("cargo:rerun-if-changed={}", dir.display());
    }
}

/// A Mac share's sound: Apple's picker heard and ScreenCaptureKit's audio
/// (src/sharing/audio/macos.m). Its frameworks are linked with the rest of
/// the system's (the Swift package).
fn build_mac_share_sound() {
    const SHARE_SOUND: &str = "src/sharing/audio/macos.m";
    cc::Build::new()
        .file(SHARE_SOUND)
        .flag("-fobjc-arc")
        .warnings(true)
        .compile("rift_share_sound_mac");
    println!("cargo:rerun-if-changed={SHARE_SOUND}");
}

/// Apple's share picker, heard beside libwebrtc's capturer
/// (src/screenshare/picker_mac.rs). Its framework is linked with the rest of
/// the system's (macos-link-libs.txt, the Swift package) as well.
fn build_mac_picker() {
    const PICKER: &str = "src/screenshare/picker_mac.m";
    cc::Build::new().file(PICKER).flag("-fobjc-arc").warnings(true).compile("rift_picker_mac");
    println!("cargo:rustc-link-lib=framework=ScreenCaptureKit");
    println!("cargo:rerun-if-changed={PICKER}");
}

/// The Mac's chat video and sound player is Objective-C, since
/// AVFoundation's delegates and blocks are (src/clips/macos). The frameworks
/// are the app's to link (rust_builder/macos's Package.swift), and named here
/// for the list rustc prints with the library.
fn build_mac_av() {
    const SOURCES: [&str; 4] = [
        "src/clips/macos/av_loader.m",
        "src/clips/macos/av_player.m",
        "src/clips/macos/av_poster.m",
        "src/clips/macos/av_sound.c",
    ];
    const HEADERS: [&str; 2] = ["src/clips/macos/av_clip.h", "src/clips/macos/av_loader.h"];
    cc::Build::new()
        .files(SOURCES)
        .flag("-fobjc-arc")
        .flag("-Wall")
        .compile("rift_av");
    for file in SOURCES.iter().chain(&HEADERS) {
        println!("cargo:rerun-if-changed={file}");
    }
    for framework in [
        "AppKit",
        "AudioToolbox",
        "AVFoundation",
        "CoreMedia",
        "CoreVideo",
        "Foundation",
        "QuartzCore",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}

/// `native/mac_share` into a static library of this crate's, with the
/// frameworks it calls. The app's Swift package links the same frameworks
/// (`rust_builder/macos/rust_lib_rift/Package.swift`).
fn build_mac_share() {
    const DIR: &str = "native/mac_share";
    for file in ["mac_share.h", "vt_encoder.c", "sck_capture.m"] {
        println!("cargo:rerun-if-changed={DIR}/{file}");
    }
    cc::Build::new()
        .file(format!("{DIR}/vt_encoder.c"))
        .file(format!("{DIR}/sck_capture.m"))
        .include(DIR)
        .flag("-fobjc-arc")
        .warnings(true)
        .compile("rift_mac_share");
    for framework in [
        "CoreFoundation",
        "CoreMedia",
        "CoreVideo",
        "Foundation",
        "ScreenCaptureKit",
        "VideoToolbox",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
