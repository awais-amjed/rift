import '../../../../../data/classes/search_level.dart';
import '../../../../../logic/services/byte_format.dart';
import '../../../../../logic/services/search/search_index.dart';

/// How much space a level would take: what a message takes in the index now,
/// times the conversations it holds, times the level's depth. Before
/// anything is held a message is guessed at [guess] bytes.
abstract final class SearchEstimate {
  static const guess = 700;

  /// Null for everything, which depends on how long each history is.
  static int? bytesFor(SearchLevel level, SearchStats stats) {
    final keep = level.keep;
    if (keep == null) return null;
    final each = stats.messages > 0 ? stats.bytes ~/ stats.messages : guess;
    return each * stats.conversations * keep;
  }

  /// Beside the level's name; null while the index knows of no
  /// conversation yet, and there is nothing to multiply.
  static String? label(SearchLevel level, SearchStats stats) {
    final bytes = bytesFor(level, stats);
    if (bytes == null) return 'depends on history';
    if (stats.conversations == 0) return null;
    return 'About ${humanSize(bytes)}';
  }
}
