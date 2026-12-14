import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every call starts on DPDFNet-8, whatever the last one's end did.
///
/// The end of a call gives DPDFNet-8 another go first thing, but libwebrtc
/// runs the mic through the filter until the room's connection closes, a
/// muted track included. Five slow frames in that tail, on a computer still
/// busy with a game, put it back on DPDFNet-2, and the next call started
/// there. So the join gives it another go too, before the room connects:
/// the last room is gone by then, and the new mic not yet open. A channel
/// call and a DM call both join through `_joinRoom`.
void main() {
  test('the join gives DPDFNet-8 another go before the room connects', () {
    final source = File(
      'lib/logic/cubits/livekit/livekit_connection.dart',
    ).readAsStringSync();
    final join = source.indexOf('Future<void> _joinRoom(');
    expect(join, isNot(-1));
    final starting = source.indexOf('NoiseFilter.callStarting()', join);
    final connect = source.indexOf('await room.connect(', join);
    expect(connect, isNot(-1));
    expect(starting, isNot(-1), reason: '_joinRoom never calls callStarting');
    expect(starting, lessThan(connect));
  });
}
