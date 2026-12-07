import 'dart:ffi';
import 'dart:io';

/// Where the C functions the desktop's noise filter and clip tap export are
/// (`native/noise_filter`, `native/call_clip`): the executable on Linux and
/// Windows, whose runners link them; on the Mac the Rust library carries them
/// (`rust/build.rs`), linked whole into the app and found through the process
/// as Rust's own are (`rustLibraryFor`).
DynamicLibrary runnerSymbols() =>
    Platform.isMacOS ? DynamicLibrary.process() : DynamicLibrary.executable();
