import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:rift/logic/services/voice_check.dart';

StatsReport _inbound(Map<String, Object> values) =>
    StatsReport('IT01A1', 'inbound-rtp', 0, {'kind': 'audio', ...values});

VoiceCheck _check({VoiceInbound? before, VoiceInbound? after}) => VoiceCheck(
  identity: 'u1~d1',
  source: 'microphone',
  subscribed: true,
  sendingAsked: true,
  playing: true,
  mutedByThem: false,
  decryption: 'kOk',
  mutedHere: false,
  volume: 1.0,
  before: before,
  after: after,
);

void main() {
  group('VoiceInbound.from', () {
    test('reads the audio inbound-rtp report', () {
      final read = VoiceInbound.from([
        StatsReport('CP1', 'candidate-pair', 0, {'currentRoundTripTime': 0.1}),
        _inbound({
          'packetsReceived': 500,
          'packetsLost': 2,
          'concealedSamples': 960,
          'totalSamplesReceived': 48000,
          'audioLevel': 0.25,
          'totalAudioEnergy': 0.0125,
        }),
      ])!;
      expect(read.packets, 500);
      expect(read.lost, 2);
      expect(read.concealed, 960);
      expect(read.samples, 48000);
      expect(read.level, 0.25);
      expect(read.energy, 0.0125);
    });

    test('has no energy where the platform reports none', () {
      final read = VoiceInbound.from([
        _inbound({'packetsReceived': 5}),
      ])!;
      expect(read.energy, isNull);
    });

    test('is null for a receiver nothing was sent to', () {
      expect(VoiceInbound.from(const []), isNull);
      expect(
        VoiceInbound.from([
          StatsReport('IT02V', 'inbound-rtp', 0, {'kind': 'video'}),
        ]),
        isNull,
      );
    });
  });

  group('SubscriberIntake.bytesFrom', () {
    test('reads what the transport took in', () {
      expect(
        SubscriberIntake.bytesFrom([
          StatsReport('T01', 'transport', 0, {'bytesReceived': 9000}),
          StatsReport('CP1', 'candidate-pair', 0, {'bytesReceived': 4}),
        ]),
        9000,
      );
    });

    test('adds up the candidate pairs where there is no transport report', () {
      expect(
        SubscriberIntake.bytesFrom([
          StatsReport('CP1', 'candidate-pair', 0, {'bytesReceived': 4}),
          StatsReport('CP2', 'candidate-pair', 0, {'bytesReceived': 6}),
        ]),
        10,
      );
    });

    test('is null with nothing to read it from', () {
      expect(SubscriberIntake.bytesFrom(const []), isNull);
    });
  });

  group('VoiceCheck.describe', () {
    test('says how much arrived between the two reads', () {
      const a = VoiceInbound(
        packets: 100,
        lost: 0,
        concealed: 0,
        samples: 4800,
      );
      const b = VoiceInbound(
        packets: 150,
        lost: 1,
        concealed: 480,
        samples: 52800,
        level: 0.5,
      );
      final line = _check(before: a, after: b).describe();
      expect(line, startsWith('[Voice check] u1~d1 microphone: '));
      expect(line, contains('decryption kOk'));
      expect(line, contains('packets +50, lost +1'));
      expect(line, contains('concealed 480 of 48000 samples, level 0.500'));
    });

    test('says so when there were no stats to read', () {
      expect(_check().describe(), contains('no receive stats'));
    });
  });
}
