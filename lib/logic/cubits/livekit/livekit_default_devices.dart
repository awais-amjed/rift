part of 'livekit_cubit.dart';

/// Windows only: keeping the call on the devices chosen for it as Windows'
/// own change under it.
///
/// A call on "System default" was put on the endpoint Windows named the
/// default when it joined, and WebRTC's device module stays on that endpoint
/// ([AudioDevices.systemDefault]). So a headset that Windows made the default
/// mid-call got nothing of the call, while a share watched after it played
/// there, its player opening the default afresh. Each device change during
/// the call is therefore checked here, and the call moved where a join would
/// put it now ([AudioDevices.movedTo]): to the new default, to the default
/// when a chosen device is unplugged, and back to it once it returns. A
/// share's player follows the default by itself (`watching/sound/windows.rs`).
mixin _DefaultDevicesMixin on Cubit<LiveKitState> {
  AppCubit get _appCubit;
  String? get _captureDeviceId;
  Future<void> refreshAudioInput(String? deviceId);

  StreamSubscription<void>? _deviceChanges;
  Timer? _deviceChangeSettle;

  /// Starts following device changes, for a call now connected. Called
  /// after the saved devices are applied, so that is where it starts from.
  // Called from `_LiveKitConnectionMixin`, whose abstract declaration the
  // unused-element check can't follow.
  // ignore: unused_element
  void _followDeviceChanges() {
    if (!HostPlatform.followsDefaultAudioDeviceByHand) return;
    _deviceChanges ??= AudioDevices.changes.listen((_) {
      // Plugging a headset in is several changes in a row: one move, after
      // the last.
      _deviceChangeSettle?.cancel();
      _deviceChangeSettle = Timer(
        K.deviceChangeSettle,
        () => unawaited(_moveToChosenDevices()),
      );
    });
  }

  // Called from `_LiveKitLeaveMixin`; see [_followDeviceChanges] on the ignore.
  // ignore: unused_element
  void _stopFollowingDeviceChanges() {
    _deviceChangeSettle?.cancel();
    _deviceChangeSettle = null;
    unawaited(_deviceChanges?.cancel());
    _deviceChanges = null;
  }

  Future<void> _moveToChosenDevices() async {
    final room = state.room;
    if (room == null) return;
    if (state.connectionState != LiveKitConnectionState.connected) return;
    final app = _appCubit.state;
    try {
      final output = await AudioDevices.movedTo(
        chosenId: app.callOutputId,
        inForce: AudioDevices.outputInForce,
        isInput: false,
      );
      if (output != null && state.room == room) {
        HelperMethods.printDebug(
          '[LiveKit] devices changed: the call plays on '
          '"${AudioDevices.labelOf(output)}" now',
        );
        await AudioDevices.select(output, isInput: false, room: room);
      }
      final input = await AudioDevices.movedTo(
        chosenId: app.inputDeviceId,
        inForce: _captureDeviceId,
        isInput: true,
      );
      if (input != null && state.room == room) {
        HelperMethods.printDebug(
          '[LiveKit] devices changed: the mic is '
          '"${AudioDevices.labelOf(input)}" now',
        );
        await AudioDevices.select(input, isInput: true, room: room);
        // Remade naming it, or the plugin puts it back on the first input.
        await refreshAudioInput(input.deviceId);
      }
    } catch (e) {
      HelperMethods.printDebug('[LiveKit] following a device change: $e');
    }
  }
}
