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
    expect(settings.lowerMine, isFalse);
    expect(settings.lowerMinePercent, 50);
  });

  test('a JSON round trip keeps everything, under snake_case keys', () {
    const settings = DeadPlayerSettings(
      report: true,
      token: 'abc',
      hearing: DeadHearing.lower,
      hearingPercent: 30,
      lowerMine: true,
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
}
