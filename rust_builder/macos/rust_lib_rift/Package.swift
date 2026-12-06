// swift-tools-version: 5.9
//
// Links Rift's Rust library into the Mac app when Flutter builds with Swift
// Package Manager. The library is built elsewhere (scripts/macos/build_rust.sh
// on Linux, or CI's Mac for a release) and copied to
// Frameworks/librust_lib_rift.a beside this file before the app is built;
// nothing here runs cargo. rust_lib_rift.podspec beside this folder is the
// CocoaPods path, left for anyone building with Swift Package Manager off.
//
// -force_load links every object, since Dart looks the bridge's symbols, and
// the noise filter's and clip tap's C functions, up at run time from the
// process (lib/logic/services/rust_library.dart, runner_symbols.dart) and the
// linker sees nothing calling them. -export_dynamic keeps them through a
// release build's dead stripping, which in an executable otherwise keeps only
// what the entry point reaches: without it the release app had lost every one
// and stopped at RustLib.init, a black window (Dec 2 2026). It keeps every
// other global too: RiftChat went from 25 MB to 61 MB. The libraries below are the ones rustc lists for the
// static library (rust/target/macos-link-libs.txt, from
// `--print native-static-libs`): LiveKit's WebRTC needs most of them, and the
// podspec never declared them. libSystem, libc and libm come with every link;
// clang's own runtime (clang_rt.osx) is linked by Xcode's clang driver.
import Foundation
import PackageDescription

let library = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .appendingPathComponent("Frameworks/librust_lib_rift.a")
  .path

let frameworks = [
  "AppKit", "AudioToolbox", "AVFoundation", "CoreAudio", "CoreFoundation",
  "CoreGraphics", "CoreMedia", "CoreVideo", "Foundation", "IOKit", "IOSurface",
  "Metal", "MetalKit", "OpenGL", "QuartzCore", "ScreenCaptureKit", "Security",
  "SystemConfiguration", "VideoToolbox",
]

let package = Package(
  name: "rust_lib_rift",
  platforms: [.macOS("15.0")],
  products: [
    .library(name: "rust-lib-rift", targets: ["rust_lib_rift"])
  ],
  targets: [
    .target(
      name: "rust_lib_rift",
      linkerSettings: [
        .unsafeFlags(["-Xlinker", "-force_load", "-Xlinker", library, "-Xlinker", "-export_dynamic"]),
        .linkedLibrary("c++"),
        .linkedLibrary("iconv"),
        .linkedLibrary("objc"),
      ] + frameworks.map { .linkedFramework($0) }
    )
  ]
)
