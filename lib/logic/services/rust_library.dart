/// [rustLibraryFor], behind a conditional export: the real one opens the
/// process through `dart:ffi`, which the web build cannot compile.
library;

export 'rust_library_stub.dart' if (dart.library.ffi) 'rust_library_ffi.dart';
