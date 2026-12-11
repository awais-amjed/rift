import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

/// How much of each conversation message search keeps: its newest [keep]
/// messages, any number from [min] to [max], or all of them
/// (`docs/message-search/DESIGN.md`, *What gets indexed, and how much*). A
/// limit, not a target: whatever falls past it is trimmed, and a lower level
/// trims what is held at once.
class SearchLevel extends Equatable {
  /// Null keeps everything.
  final int? keep;

  const SearchLevel._(this.keep);

  const SearchLevel.everything() : keep = null;

  /// Held to [min]..[max]: below 50 a conversation keeps less than the page
  /// it opens on, and past 100,000 "Everything" is what was meant.
  factory SearchLevel.newest(int count) => SearchLevel._(count.clamp(min, max));

  static const int min = 50;
  static const int max = 100000;

  /// The default: the least kept, and the least downloaded.
  static const SearchLevel fifty = SearchLevel._(50);

  bool get isEverything => keep == null;

  String get label => switch (keep) {
    final n? => 'Newest ${NumberFormat.decimalPattern().format(n)}',
    null => 'Everything',
  };

  /// Saved as the number, or `everything`. The four levels saved before any
  /// number could be (2.4.0) still read as theirs; a save from before the
  /// setting, or a value this build does not know, is the default.
  static SearchLevel fromJson(Object? value) => switch (value) {
    final int n => SearchLevel.newest(n),
    'everything' => const SearchLevel.everything(),
    'thousand' => SearchLevel.newest(1000),
    'twoThousand' => SearchLevel.newest(2000),
    _ => fifty,
  };

  Object toJson() => keep ?? 'everything';

  @override
  List<Object?> get props => [keep];
}
