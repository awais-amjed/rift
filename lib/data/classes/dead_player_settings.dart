import 'package:equatable/equatable.dart';

import '../enums/dead_hearing.dart';

export '../enums/dead_hearing.dart';

/// What to do about CS2 deaths in a call (#27), kept in `AppState`.
///
/// [report] and [token] are this computer's part: whether Rift wrote its file
/// into CS2's `cfg` folder, and the token in it. [hearing] is what you do
/// with others while they are dead; [mine] is what you ask the living to do
/// with you, sent along with your death ([lowerMineTo]). Your mic is never
/// turned down: dead players still hear each other at full volume.
///
/// [people] holds a choice made for one person (their right-click menu or
/// profile), by user id; anyone not in it gets [hearing].
class DeadPlayerSettings extends Equatable {
  final bool report;
  final String? token;
  final DeadHearing hearing;
  final int hearingPercent;
  final DeadHearing mine;
  final int lowerMinePercent;
  final Map<String, PersonDeadHearing> people;

  const DeadPlayerSettings({
    this.report = false,
    this.token,
    this.hearing = DeadHearing.normal,
    this.hearingPercent = 50,
    this.mine = DeadHearing.normal,
    this.lowerMinePercent = 50,
    this.people = const {},
  });

  /// The percent [mine] asks the living to hear you at while you are dead:
  /// null for Normal, 0 for Mute.
  int? get lowerMineTo => switch (mine) {
    DeadHearing.normal => null,
    DeadHearing.lower => lowerMinePercent,
    DeadHearing.mute => 0,
  };

  /// What you do with [userId] while they are dead: their own choice, or
  /// the one for everyone.
  PersonDeadHearing hearingFor(String userId) =>
      people[userId] ??
      PersonDeadHearing(hearing: hearing, percent: hearingPercent);

  /// The choice made for [userId] alone, or null for "use my setting".
  PersonDeadHearing? choiceFor(String userId) => people[userId];

  /// Sets [userId]'s own choice; null goes back to the one for everyone.
  DeadPlayerSettings forPerson(String userId, PersonDeadHearing? choice) {
    final next = Map<String, PersonDeadHearing>.from(people);
    if (choice == null) {
      next.remove(userId);
    } else {
      next[userId] = choice;
    }
    return DeadPlayerSettings(
      report: report,
      token: token,
      hearing: hearing,
      hearingPercent: hearingPercent,
      mine: mine,
      lowerMinePercent: lowerMinePercent,
      people: next,
    );
  }

  /// A percent a "Lower to" can be: not 0, which is Mute, nor 100, which is
  /// Normal.
  static int clampPercent(int percent) => percent.clamp(1, 99);

  DeadPlayerSettings copyWith({
    bool? report,
    String? token,
    bool clearToken = false,
    DeadHearing? hearing,
    int? hearingPercent,
    DeadHearing? mine,
    int? lowerMinePercent,
  }) => DeadPlayerSettings(
    report: report ?? this.report,
    token: clearToken ? null : (token ?? this.token),
    hearing: hearing ?? this.hearing,
    hearingPercent: clampPercent(hearingPercent ?? this.hearingPercent),
    mine: mine ?? this.mine,
    lowerMinePercent: clampPercent(lowerMinePercent ?? this.lowerMinePercent),
    people: people,
  );

  factory DeadPlayerSettings.fromJson(Map<String, dynamic> json) {
    int percent(Object? value) =>
        value is num ? clampPercent(value.round()) : 50;
    final token = json['token'];
    final people = json['people'];
    return DeadPlayerSettings(
      report: json['report'] == true,
      token: token is String && token.isNotEmpty ? token : null,
      hearing: DeadHearing.fromString(json['hearing'] as String?),
      hearingPercent: percent(json['hearing_percent']),
      // Before Mute it was a switch for Lower.
      mine: json['mine'] is String
          ? DeadHearing.fromString(json['mine'] as String)
          : json['lower_mine'] == true
          ? DeadHearing.lower
          : DeadHearing.normal,
      lowerMinePercent: percent(json['lower_mine_percent']),
      people: {
        if (people is Map)
          for (final entry in people.entries)
            if (entry.key is String && entry.value is Map)
              entry.key as String: PersonDeadHearing.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              ),
      },
    );
  }

  Map<String, dynamic> toJson() => {
    'report': report,
    'token': token,
    'hearing': hearing.toJson(),
    'hearing_percent': hearingPercent,
    'mine': mine.toJson(),
    'lower_mine_percent': lowerMinePercent,
    'people': {
      for (final entry in people.entries) entry.key: entry.value.toJson(),
    },
  };

  @override
  List<Object?> get props => [
    report,
    token,
    hearing,
    hearingPercent,
    mine,
    lowerMinePercent,
    people,
  ];
}

/// Normal, Lower to [percent], or Mute, for a dead player.
class PersonDeadHearing extends Equatable {
  final DeadHearing hearing;
  final int percent;

  const PersonDeadHearing({
    this.hearing = DeadHearing.normal,
    this.percent = 50,
  });

  factory PersonDeadHearing.fromJson(Map<String, dynamic> json) {
    final percent = json['percent'];
    return PersonDeadHearing(
      hearing: DeadHearing.fromString(json['hearing'] as String?),
      percent: percent is num
          ? DeadPlayerSettings.clampPercent(percent.round())
          : 50,
    );
  }

  Map<String, dynamic> toJson() => {
    'hearing': hearing.toJson(),
    'percent': percent,
  };

  @override
  List<Object?> get props => [hearing, percent];
}
