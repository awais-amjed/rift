import 'dart:async';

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

  /// Whether the call's model is on DPDFNet-2 because it was too slow.
  final bool Function() _steppedDown;

  /// Has the large model go again.
  final void Function() _stepUp;

  DpdfnetStepUp({
    required bool Function() steppedDown,
    required void Function() stepUp,
  }) : _steppedDown = steppedDown,
       _stepUp = stepUp;

  bool _inCall = false;

  /// Whether the model was already down when the game started, so the game
  /// was not why.
  bool _downBeforeGame = false;

  Timer? _timer;

  /// A call starts on the large model, so a drop in it while a game that
  /// was already open runs is that game's.
  void callStarted() {
    _inCall = true;
    _downBeforeGame = false;
  }

  void gameStarted() {
    // One starting within the grace of another (a restart, the next game)
    // finds the model down because of the last one, not from before.
    final afterAGame = _timer != null;
    _timer?.cancel();
    _timer = null;
    if (!afterAGame) _downBeforeGame = _inCall && _steppedDown();
  }

  void gameStopped() {
    if (!_inCall || _downBeforeGame || !_steppedDown()) return;
    _timer?.cancel();
    _timer = Timer(grace, () {
      _timer = null;
      if (_inCall && _steppedDown()) _stepUp();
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
