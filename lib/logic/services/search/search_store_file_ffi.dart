import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

/// The index's file at [path], opened or created.
CommonDatabase openSearchFile(String path) => sqlite3.open(path);

/// An index in memory, for tests.
CommonDatabase openSearchMemory() => sqlite3.openInMemory();
