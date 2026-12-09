import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/dead_player_settings.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';

void main() {
  test('the defaults: off, Normal, 50% both ways', () {
    const settings = DeadPlayerSettings();
    expect(settings.report, isFalse);
    expect(settings.token, isNull);
    expect(settings.hearing, DeadHearing.normal);
    expect(settings.hearingPercent, 50);
    expect(settings.mine, DeadHearing.normal);
    expect(settings.lowerMinePercent, 50);
  });

  test('a JSON round trip keeps everything, under snake_case keys', () {
    const settings = DeadPlayerSettings(
      report: true,
      token: 'abc',
      hearing: DeadHearing.lower,
      hearingPercent: 30,
      mine: DeadHearing.mute,
      lowerMinePercent: 40,
    );
    final json = settings.toJson();
    expect(json.keys, containsAll(['hearing_percent', 'lower_mine_percent']));
    expect(DeadPlayerSettings.fromJson(json), settings);
  });

  test('odd values are read safely', () {
    final settings = DeadPlayerSettings.fromJson({
      'hearing': 'shout',
      'hearing_percent': 500,
      'lower_mine_percent': 0,
    });
    expect(settings.hearing, DeadHearing.normal);
    expect(settings.hearingPercent, 99);
    expect(settings.lowerMinePercent, 1);
  });

  test('"When I\'m dead" saved as Lower before Mute came is read as Lower', () {
    expect(
      DeadPlayerSettings.fromJson(const {'lower_mine': true}).mine,
      DeadHearing.lower,
    );
    expect(
      DeadPlayerSettings.fromJson(const {'lower_mine': false}).mine,
      DeadHearing.normal,
    );
  });

  test('what "When I\'m dead" asks of others', () {
    expect(const DeadPlayerSettings().lowerMineTo, isNull);
    expect(
      const DeadPlayerSettings(
        mine: DeadHearing.lower,
        lowerMinePercent: 30,
      ).lowerMineTo,
      30,
    );
    expect(const DeadPlayerSettings(mine: DeadHearing.mute).lowerMineTo, 0);
  });

  test('copyWith can clear the token', () {
    const settings = DeadPlayerSettings(report: true, token: 'abc');
    expect(settings.copyWith(report: false, clearToken: true).token, isNull);
    expect(settings.copyWith(report: false).token, 'abc');
  });

  test('saved app state from before has the defaults', () {
    final state = AppState.fromJson(const {});
    expect(state.deadPlayers, const DeadPlayerSettings());
    expect(
      AppState.fromJson(
        const AppState(
          deadPlayers: DeadPlayerSettings(hearing: DeadHearing.mute),
        ).toJson(),
      ).deadPlayers.hearing,
      DeadHearing.mute,
    );
  });

  group('a choice for one person', () {
    const ana = PersonDeadHearing(hearing: DeadHearing.mute);
    const ben = PersonDeadHearing(hearing: DeadHearing.lower, percent: 20);

    test('nobody set uses the choice for everyone', () {
      const settings = DeadPlayerSettings(
        hearing: DeadHearing.lower,
        hearingPercent: 30,
      );
      expect(
        settings.hearingFor('ana'),
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 30),
      );
      expect(settings.choiceFor('ana'), isNull);
    });

    test('a person set uses their own', () {
      final settings = const DeadPlayerSettings().forPerson('ana', ana);
      expect(settings.hearingFor('ana'), ana);
      expect(settings.choiceFor('ana'), ana);
      expect(settings.hearingFor('ben'), const PersonDeadHearing());
    });

    test('back to "use my setting" forgets them', () {
      final settings = const DeadPlayerSettings()
          .forPerson('ana', ana)
          .forPerson('ana', null);
      expect(settings.people, isEmpty);
    });

    test('a JSON round trip keeps them', () {
      final settings = const DeadPlayerSettings()
          .forPerson('ana', ana)
          .forPerson('ben', ben);
      final json = settings.toJson();
      expect(DeadPlayerSettings.fromJson(json), settings);
    });

    test('changing the rest keeps them', () {
      final settings = const DeadPlayerSettings()
          .forPerson('ana', ana)
          .copyWith(hearing: DeadHearing.mute);
      expect(settings.choiceFor('ana'), ana);
    });

    test('odd entries are dropped or made safe', () {
      final settings = DeadPlayerSettings.fromJson({
        'people': {
          'ana': {'hearing': 'lower', 'percent': 500},
          'ben': 'mute',
          'cy': {'hearing': 'shout'},
        },
      });
      expect(
        settings.choiceFor('ana'),
        const PersonDeadHearing(hearing: DeadHearing.lower, percent: 99),
      );
      expect(settings.choiceFor('ben'), isNull);
      expect(settings.choiceFor('cy'), const PersonDeadHearing());
    });
  });
}
