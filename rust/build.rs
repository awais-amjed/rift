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
    // the frames (`src/screenshare/encoder/`), through FFmpeg. macOS has the
    // OS's own encoder inside LiveKit.
    if matches!(os.as_str(), "windows" | "linux") {
        println!("cargo:rustc-cfg=gpu_encoder");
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
    // The Mac's chat video and sound player is Objective-C, since
    // AVFoundation's delegates and blocks are (src/clips/macos). The
    // frameworks are the app's to link (rust_builder/macos's Package.swift),
    // and named here for the list rustc prints with the library.
    if os == "macos" {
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
    println!("cargo:rerun-if-changed=build.rs");
}
