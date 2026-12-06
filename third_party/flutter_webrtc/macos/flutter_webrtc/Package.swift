// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "flutter_webrtc",
    platforms: [
        .macOS("10.15")
    ],
    products: [
        .library(name: "flutter-webrtc", targets: ["flutter_webrtc"]),
        // Lets dependent plugins (e.g. livekit_client) import WebRTC without
        // declaring a second copy of the binary target.
        .library(name: "WebRTC", targets: ["WebRTC"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        // RIFT PATCH 7: Rift's build of webrtc-sdk's 150.7871.04 for Apple
        // Silicon Macs, with the CoreAudio module's mic on its own IOProc
        // (branch rift-webrtc-mac-framework of Rift's fork of LiveKit's Rust
        // SDKs, RIFT.md there).
        .binaryTarget(
            name: "WebRTC",
            url: "https://github.com/awais-amjed/livekit-rust-sdks/releases/download/rift-webrtc-framework-150.7871.04-1/WebRTC.xcframework.zip",
            checksum: "1d3f5aa953e288b317b188b7e1aaf74ce46669d9dd93b55b22b8be762730bfe7"
        ),
        .target(
            name: "flutter_webrtc",
            dependencies: [
                "WebRTC",
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            cSettings: [
                .headerSearchPath("include/flutter_webrtc")
            ],
            linkerSettings: [
                // Ends up weak-linked (LC_LOAD_WEAK_DYLIB) like the podspec's weak_frameworks:
                // all ScreenCaptureKit usage is @available-guarded and the 10.15 platform
                // minimum above predates the framework, so clang weak-imports its symbols
                // and no explicit weak_framework flag is needed. This holds as long as
                // ScreenCaptureKit APIs are only used behind availability checks.
                .linkedFramework("ScreenCaptureKit"),
                // RIFT PATCH 8: RiftCallRoute reads CoreAudio's devices.
                .linkedFramework("CoreAudio")
            ]
        )
    ]
)
