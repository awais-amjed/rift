import 'dart:async';

/// How many times the call's DPDFNet went over to DPDFNet-2 because the
/// computer was too slow for DPDFNet-8, a count that only goes up, and how
/// long the latest drop has stood: null while it is on DPDFNet-8, or not in
/// use (`NoiseFilter.largeDpdfnetDrops`).
typedef DpdfnetDrops = ({int count, Duration? downFor});

/// Puts DPDFNet-8 back once a game it gave way to has closed. A computer
/// too slow for DPDFNet-8 beside a game drops to DPDFNet-2 for the rest of
/// the call (`rust/src/dpdfnet`), and on a decent one that is mostly the
/// game's doing: the rest of the call need not sound like it (the owner's
/// call, Dec 14 2026). So [grace] after the last game closes, the large
/// model gets another go, as it does with each new call.
///
/// Only a drop that came while a game ran: a computer already too slow
/// before it would answer the step back up with a moment of crackle and
/// drop again. Should DPDFNet-8 still be too slow, it drops again by itself.
class DpdfnetStepUp {
  /// From the game closing, which the scan sees up to five seconds late
  /// (`RunningGameCubit.every`): a game restarting, or the next one loading,
  /// comes within it.
  static const grace = Duration(seconds: 30);

  /// How long before the scan saw a game a drop is still the game's. The
  /// scan sees one up to five seconds late, and launch is when a game's load
  /// is heaviest, some of it before its own process is there (a launcher,
  /// anti-cheat).
  static const launch = Duration(seconds: 15);

  final DpdfnetDrops Function() _drops;

  /// Has the large model go again.
  final void Function() _stepUp;

  DpdfnetStepUp({
    required DpdfnetDrops Function() drops,
    required void Function() stepUp,
  }) : _drops = drops,
       _stepUp = stepUp;

  bool _inCall = false;

  /// The drops counted as the call's room started. A drop still standing
  /// from before (the last room's last frames, run after its model had
  /// another go) is not one this room's game came after.
  int _dropsAtStart = 0;

  /// Whether the model was already down when the game started, so the game
  /// was not why.
  bool _downBeforeGame = false;

  Timer? _timer;

  /// For each room, a channel switched to and a rejoin too: a room starts on
  /// the large model (`NoiseFilter.callEnded`), so a drop in it while a game
  /// that was already open runs is that game's.
  void callStarted() {
    _inCall = true;
    _downBeforeGame = false;
    _dropsAtStart = _drops().count;
    _timer?.cancel();
    _timer = null;
  }

  void gameStarted() {
    // One starting within the grace of another (a restart, the next game)
    // finds the model down because of the last one, not from before.
    final afterAGame = _timer != null;
    _timer?.cancel();
    _timer = null;
    if (afterAGame || !_inCall) return;
    final drops = _drops();
    final downFor = drops.downFor;
    _downBeforeGame =
        downFor != null && downFor > launch && drops.count != _dropsAtStart;
  }

  void gameStopped() {
    if (!_inCall || _downBeforeGame || _drops().downFor == null) return;
    _timer?.cancel();
    _timer = Timer(grace, () {
      _timer = null;
      if (_inCall && _drops().downFor != null) _stepUp();
    });
  }

  /// The next call starts on the large model anyway (`NoiseFilter.callEnded`).
  void callEnded() {
    _inCall = false;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => callEnded();
}
