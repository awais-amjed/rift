//! One `desktop` cfg instead of `any(windows, linux, macos)` on every item,
//! and one `gpu_encoder` for the two of them where Rift encodes on the GPU.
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
    println!("cargo:rerun-if-changed=build.rs");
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
