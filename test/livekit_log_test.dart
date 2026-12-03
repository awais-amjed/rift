import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/livekit_log.dart';

/// LiveKit's lines go into a log people send, so nothing the server sends
/// whole, and no session description, may come with them.
void main() {
  test('keeps a one-line message as it is', () {
    expect(
      LiveKitLog.lineOf('attemptReconnect: full reconnect failed'),
      'attemptReconnect: full reconnect failed',
    );
  });

  test('keeps only the first line of a message printed whole', () {
    expect(
      LiveKitLog.lineOf(
        '[SignalEvent] SignalRoomUpdateEvent(room: sid: RM_1\n'
        'turnPassword: secret\n)',
      ),
      '[SignalEvent] SignalRoomUpdateEvent(room: sid: RM_1',
    );
  });

  test('cuts a session description', () {
    expect(
      LiveKitLog.lineOf(
        'unable to set offer, error: x, sdp: v=0 c=IN IP4 10.0.0.2',
      ),
      'unable to set offer, error: x, sdp: (left out)',
    );
  });
}
