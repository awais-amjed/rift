import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

/// Where `RustLib.init` finds the Rust library on [platform], or null for the
/// bridge's own loader.
///
/// The Mac links the library statically into the app, through the
/// `rust_lib_rift` Swift package (`rust_builder/macos`), so its symbols are in
/// the process itself: there is no `rust_lib_rift.framework` for the bridge to
/// look for, as there is a `.so` or `.dll` on Linux, Windows and Android.
ExternalLibrary? rustLibraryFor(TargetPlatform platform) =>
    platform == TargetPlatform.macOS
    ? ExternalLibrary.process(iKnowHowToUseIt: true)
    : null;
