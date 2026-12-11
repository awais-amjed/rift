/// How much of each conversation message search keeps: its newest 50, 1,000
/// or 2,000 messages, or all of them (`docs/message-search/DESIGN.md`, *What
/// gets indexed, and how much*). A limit, not a target: whatever falls past
/// it is trimmed, and a lower level trims what is held at once.
enum SearchLevel {
  fifty,
  thousand,
  twoThousand,
  everything;

  /// Null keeps everything.
  int? get keep => switch (this) {
    fifty => 50,
    thousand => 1000,
    twoThousand => 2000,
    everything => null,
  };

  String get label => switch (this) {
    fifty => 'Newest 50',
    thousand => 'Newest 1,000',
    twoThousand => 'Newest 2,000',
    everything => 'Everything',
  };

  /// A save from before the setting, or a value this build does not know,
  /// is the default: the least kept, and the least downloaded.
  static SearchLevel fromString(String? value) =>
      values.asNameMap()[value] ?? fifty;

  String toJson() => name;
}
