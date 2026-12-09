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

  static PlayingReach fromJson(Object? value) =>
      value is String ? values.asNameMap()[value] ?? all : all;

  String toJson() => name;
}
