/// Which servers see what you are playing (#25), while it is shown at all.
///
/// [except] and [only] each keep their own picks (`AppState.playingHiddenOn`,
/// `AppState.playingOnlyOn`), so switching between them loses neither. A
/// server joined later is shown it under [all] and [except], and not under
/// [only] until it is picked.
enum PlayingReach {
  all,
  except,
  only;

  String get label => switch (this) {
    all => 'All servers',
    except => 'All servers except…',
    only => 'Only these servers…',
  };

  /// A save from before the setting has none, which is [all], as it was
  /// then. A value this build does not know is [only]: it reaches nobody
  /// new, where [all] would show the game to servers left out.
  static PlayingReach fromJson(Object? value) =>
      value == null ? all : values.asNameMap()[value] ?? only;

  String toJson() => name;
}
