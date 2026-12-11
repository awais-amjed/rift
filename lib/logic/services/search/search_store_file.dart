/// Opening the search index's database, behind a conditional export: the
/// SQLite library is reached over `dart:ffi`, which the web build cannot
/// compile, and the web keeps no index.
library;

export 'search_store_file_stub.dart'
    if (dart.library.ffi) 'search_store_file_ffi.dart';
