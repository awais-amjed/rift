import 'package:sqlite3/common.dart';

/// The web's: no index, so nothing ever asks.
CommonDatabase openSearchFile(String path) =>
    throw UnsupportedError('No search index on the web');

CommonDatabase openSearchMemory() =>
    throw UnsupportedError('No search index on the web');
