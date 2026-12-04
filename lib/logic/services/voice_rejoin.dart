import 'package:livekit_client/livekit_client.dart' as lk;

/// When a call joins again by itself, rather than handing the user an error.
///
/// Found by replacing the voice server's credentials under a live call
/// between two desktop clients: every token minted before that is signed with
/// a key LiveKit no longer knows, so a call in progress loses its connection
/// and cannot get it back with the token it holds — the SDK retries with that
/// token for about 45 seconds and then gives up. Both dropped out of the call
/// without a word. A rejoin mints a new token, as every join does, and gets
/// straight back in.
abstract final class VoiceRejoin {
  /// Whether a call that dropped for [reason] should be joined again, with
  /// [reconnecting] saying whether LiveKit was reconnecting it when it did.
  ///
  /// Only the reasons where the connection gave out, not the ones where
  /// somebody ended the call. Being removed, the room being deleted, or the
  /// same device joining from somewhere else are each a decision, and joining
  /// straight back in would undo it.
  ///
  /// Except a duplicate in a reconnect. A call's identity names the device,
  /// so the duplicate there is this device's own earlier connection: a join
  /// that hung while the server was out of reach, let in when it came back,
  /// put the reconnect out (Dec 4 2026, a local LiveKit paused for four
  /// minutes mid-call). Out of a reconnect it is another tab of the same
  /// browser, which shares the device, and joining back would put that one
  /// out in turn.
  static bool rejoinsAfter(
    lk.DisconnectReason? reason, {
    bool reconnecting = false,
  }) => switch (reason) {
    lk.DisconnectReason.reconnectAttemptsExceeded ||
    lk.DisconnectReason.signalingConnectionFailure ||
    lk.DisconnectReason.serverShutdown => true,
    lk.DisconnectReason.duplicateIdentity => reconnecting,
    _ => false,
  };
}
