import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// What a remote audio track's receiver had taken in when it was read.
class VoiceInbound {
  final int packets;
  final int lost;
  final int concealed;
  final int samples;
  final double? level;

  /// The sound it has played so far (`totalAudioEnergy`), measured after this
  /// listener's volume for it; null where the platform does not report it.
  /// What `SilentVoiceWatch` reads.
  final double? energy;

  const VoiceInbound({
    required this.packets,
    required this.lost,
    required this.concealed,
    required this.samples,
    this.level,
    this.energy,
  });

  /// The receiver's `inbound-rtp` audio report, or null when it has none:
  /// a receiver the server never sent anything to has no such report.
  static VoiceInbound? from(Iterable<StatsReport> reports) {
    for (final r in reports) {
      if (r.type != 'inbound-rtp') continue;
      final v = r.values;
      if (v['kind'] != null && v['kind'] != 'audio') continue;
      int count(String key) => (v[key] as num?)?.toInt() ?? 0;
      return VoiceInbound(
        packets: count('packetsReceived'),
        lost: count('packetsLost'),
        concealed: count('concealedSamples'),
        samples: count('totalSamplesReceived'),
        level: (v['audioLevel'] as num?)?.toDouble(),
        energy: (v['totalAudioEnergy'] as num?)?.toDouble(),
      );
    }
    return null;
  }
}

/// One remote audio track as this device holds it, for the log a bug report
/// carries. Someone heard by everybody else and not by you is one of three
/// things, and this says which: nothing arriving (the server stopped sending
/// it), arriving but not decrypting (a frame cryptor without the right key),
/// or arriving and decrypted but switched off here.
class VoiceCheck {
  final String identity;
  final String source;
  final bool subscribed;

  /// What the server was asked: false while this device holds the track.
  final bool sendingAsked;

  /// The track's own switch, which a mute or a hold turns off.
  final bool? playing;
  final bool mutedByThem;
  final String? decryption;
  final bool mutedHere;
  final double volume;
  final VoiceInbound? before;
  final VoiceInbound? after;

  const VoiceCheck({
    required this.identity,
    required this.source,
    required this.subscribed,
    required this.sendingAsked,
    required this.playing,
    required this.mutedByThem,
    required this.decryption,
    required this.mutedHere,
    required this.volume,
    this.before,
    this.after,
  });

  String describe() {
    String yes(bool b) => b ? 'yes' : 'no';
    final parts = [
      'subscribed ${yes(subscribed)}',
      'asked to send ${yes(sendingAsked)}',
      'playing ${playing == null ? 'no track' : yes(playing!)}',
      'muted by them ${yes(mutedByThem)}',
      'decryption ${decryption ?? 'not reported'}',
      'muted here ${yes(mutedHere)}',
      'volume ${(volume * 100).round()}%',
      _flow(),
    ];
    return '[Voice check] $identity $source: ${parts.join(', ')}';
  }

  String _flow() {
    final a = before, b = after;
    if (a == null || b == null) return 'no receive stats';
    final level = b.level == null
        ? ''
        : ', level ${b.level!.toStringAsFixed(3)}';
    return 'packets +${b.packets - a.packets}, lost +${b.lost - a.lost}, '
        'concealed ${b.concealed - a.concealed} of '
        '${b.samples - a.samples} samples$level';
  }
}

/// What a connection has taken in, from its stats: whether this listener's
/// own network is still bringing anything, so that one voice's silence is
/// not blamed on a connection that went (`SilentVoiceWatch`'s caller).
abstract final class SubscriberIntake {
  /// The transport's `bytesReceived`, or the candidate pairs' added up where
  /// a platform reports no transport; null with neither.
  static int? bytesFrom(Iterable<StatsReport> reports) {
    int? sum(String type) {
      int? total;
      for (final r in reports) {
        if (r.type != type) continue;
        final b = (r.values['bytesReceived'] as num?)?.toInt();
        if (b != null) total = (total ?? 0) + b;
      }
      return total;
    }

    return sum('transport') ?? sum('candidate-pair');
  }
}
