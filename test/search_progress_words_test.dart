import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/search/backfill_holds.dart';
import 'package:rift/logic/services/search/backfill_progress.dart';
import 'package:rift/presentation/screens/settings/widgets/search/search_progress_words.dart';

final _lobby = BackfillProgress.serverKey('L');
final _squad = BackfillProgress.serverKey('Q');
const _dms = BackfillProgress.centralKey;

String? _names(String id) => {'L': 'Rift Lobby'}[id];

SearchStatusWords _status(BackfillProgress p) =>
    SearchProgressWords.status(p, nameOf: _names);

BackfillProgress _at(
  BackfillActivity activity, {
  BackfillHold? hold,
  String? passKey,
  String? refusedKey,
  Map<String, PassProgress> passes = const {},
  Set<String> stopped = const {},
}) => BackfillProgress(
  activity: activity,
  hold: hold,
  passKey: passKey,
  refusedKey: refusedKey,
  passes: passes,
  stopped: stopped,
);

void main() {
  group('the status line', () {
    test('working on a pass is older messages, else new ones', () {
      expect(_status(_at(BackfillActivity.working, passKey: _lobby)), (
        tone: SearchStatusTone.working,
        title: 'Downloading older messages',
        line: 'One server at a time, a little at a time.',
      ));
      expect(
        _status(_at(BackfillActivity.working)).title,
        'Downloading new messages',
      );
    });

    test('a hold says why, and when it carries on', () {
      final words = {
        for (final hold in BackfillHold.values)
          hold: _status(_at(BackfillActivity.holding, hold: hold)),
      };
      expect(words.values.map((w) => w.tone).toSet(), {
        SearchStatusTone.paused,
      });
      expect(words[BackfillHold.call]!.title, "Paused while you're in a call");
      expect(words[BackfillHold.game]!.title, 'Paused while a game is running');
      expect(
        words[BackfillHold.meteredData]!.line,
        'It carries on over Wi-Fi.',
      );
      expect(
        words[BackfillHold.lowBattery]!.line,
        'It carries on when charging or above 20%.',
      );
    });

    test('a refusal names the server, or says a server', () {
      expect(_status(_at(BackfillActivity.retrying, refusedKey: _lobby)), (
        tone: SearchStatusTone.refused,
        title: "Rift Lobby didn't answer",
        line: 'Trying again shortly.',
      ));
      expect(
        _status(_at(BackfillActivity.retrying, refusedKey: _dms)).title,
        "Rift's account service didn't answer",
      );
      expect(
        _status(_at(BackfillActivity.retrying)).title,
        "A server didn't answer",
      );
      expect(
        _status(_at(BackfillActivity.retrying, refusedKey: _squad)).title,
        "A server didn't answer",
      );
    });

    test('a pass let go before it listed anything is stopped too', () {
      expect(
        _status(_at(BackfillActivity.idle, stopped: {_lobby})).title,
        'Stopped for now',
      );
      expect(
        _status(
          _at(
            BackfillActivity.idle,
            stopped: {_lobby},
            passes: {_squad: const PassProgress(done: 9, total: 9)},
          ),
        ).title,
        'Stopped for now',
      );
    });

    test('idle: not started, stopped short, or up to date', () {
      expect(
        _status(_at(BackfillActivity.idle)).tone,
        SearchStatusTone.notStarted,
      );
      expect(
        _status(
          _at(
            BackfillActivity.idle,
            passes: {
              _lobby: const PassProgress(done: 12, total: 12),
              _squad: const PassProgress(done: 3, total: 9),
            },
          ),
        ),
        (
          tone: SearchStatusTone.refused,
          title: 'Stopped for now',
          line: 'It tries again within the hour.',
        ),
      );
      expect(
        _status(
          _at(
            BackfillActivity.idle,
            passes: {_lobby: const PassProgress(done: 12, total: 12)},
          ),
        ),
        (
          tone: SearchStatusTone.done,
          title: 'Up to date',
          line: 'New messages are kept as they arrive.',
        ),
      );
    });
  });

  group("a server's row", () {
    final running = _at(
      BackfillActivity.working,
      passKey: _lobby,
      passes: {
        _lobby: const PassProgress(done: 4, total: 12),
        _squad: const PassProgress(done: 9, total: 9),
        _dms: const PassProgress(done: 14, total: 14),
      },
    );

    test('how far its pass got, in channels and DMs', () {
      expect(
        SearchProgressWords.reach(running, _lobby, dms: false),
        '4 of 12 channels and DMs',
      );
      expect(
        SearchProgressWords.reach(running, _squad, dms: false),
        'all 9 channels and DMs',
      );
      expect(SearchProgressWords.reach(running, _dms, dms: true), 'all 14 DMs');
    });

    test('one alone is counted in the singular', () {
      final one = _at(
        BackfillActivity.idle,
        passes: {
          _lobby: const PassProgress(done: 1, total: 1),
          _dms: const PassProgress(done: 0, total: 1),
        },
      );
      expect(
        SearchProgressWords.reach(one, _lobby, dms: false),
        '1 of 1 channel or DM',
      );
      expect(SearchProgressWords.reach(one, _dms, dms: true), '0 of 1 DM');
    });

    test('not reached yet: its turn while it works, nothing when idle', () {
      final other = BackfillProgress.serverKey('O');
      expect(
        SearchProgressWords.reach(running, other, dms: false),
        'waiting its turn',
      );
      expect(
        SearchProgressWords.reach(
          _at(BackfillActivity.idle),
          other,
          dms: false,
        ),
        isNull,
      );
      expect(
        SearchProgressWords.reach(
          _at(
            BackfillActivity.idle,
            passes: {_lobby: const PassProgress(done: 0, total: 0)},
          ),
          _lobby,
          dms: false,
        ),
        isNull,
      );
    });

    test('the server being read never waits its turn', () {
      // Held before its pass has listed anything: the chip says Paused, and
      // the row says only its count.
      final listing = _at(
        BackfillActivity.holding,
        hold: BackfillHold.call,
        passKey: _lobby,
      );
      expect(SearchProgressWords.reach(listing, _lobby, dms: false), isNull);
      expect(
        SearchProgressWords.reach(listing, _squad, dms: false),
        'waiting its turn',
      );
      // Refused before it listed anything: "Trying again", not its turn.
      final refused = _at(BackfillActivity.retrying, refusedKey: _lobby);
      expect(SearchProgressWords.reach(refused, _lobby, dms: false), isNull);
      expect(
        SearchProgressWords.reach(refused, _squad, dms: false),
        'waiting its turn',
      );
    });

    test('only the server being read downloads, pauses or retries', () {
      expect(
        SearchProgressWords.activityOf(running, _lobby),
        SearchRowActivity.downloading,
      );
      expect(SearchProgressWords.activityOf(running, _squad), isNull);
      expect(
        SearchProgressWords.activityOf(
          running.copyWith(
            activity: BackfillActivity.holding,
            hold: BackfillHold.call,
          ),
          _lobby,
        ),
        SearchRowActivity.paused,
      );
      expect(
        SearchProgressWords.activityOf(
          _at(BackfillActivity.retrying, refusedKey: _lobby),
          _lobby,
        ),
        SearchRowActivity.retrying,
      );
      expect(
        SearchProgressWords.activityOf(_at(BackfillActivity.idle), _lobby),
        isNull,
      );
    });

    test('a bar only for the pass under way', () {
      expect(SearchProgressWords.bar(running, _lobby), closeTo(4 / 12, 1e-9));
      expect(SearchProgressWords.bar(running, _squad), isNull);
      expect(
        SearchProgressWords.bar(
          running.copyWith(
            activity: BackfillActivity.retrying,
            refusedKey: _lobby,
            clearPassKey: true,
          ),
          _lobby,
        ),
        closeTo(4 / 12, 1e-9),
      );
      expect(
        SearchProgressWords.bar(
          running.copyWith(activity: BackfillActivity.idle, clearPassKey: true),
          _lobby,
        ),
        isNull,
      );
    });
  });
}
