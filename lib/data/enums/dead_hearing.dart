/// What a listener does with a player who is dead in CS2 (#27).
enum DeadHearing {
  normal,
  lower,
  mute;

  static DeadHearing fromString(String? value) => switch (value) {
    'lower' => DeadHearing.lower,
    'mute' => DeadHearing.mute,
    _ => DeadHearing.normal,
  };

  String toJson() => name;
}
