/// Whether you are dead in CS2, from the posts its Game State Integration
/// sends (#27).
///
/// CS2 sends the state of the player on your screen: yours while you are
/// alive, and once you die the one you are spectating. So "your own player"
/// is the one whose Steam ID is the provider's, and spectating somebody else
/// is dead only once you were seen alive in this round: joining a match as a
/// spectator, or Rift starting after you already died, is not mistaken for
/// a death that would mute you to everyone.
///
/// A death counts only while the round is being played. Freezetime, the
/// round's end, warmup, half time and the end of the match are all alive,
/// so nobody stays quiet through the gap before the next round.
class Cs2DeathWatch {
  /// How long without a post before you count as alive again. CS2 sends one
  /// at least every ten seconds (the config file's heartbeat), so this is
  /// CS2 closed or crashed, and a death it can no longer take back.
  static const silence = Duration(seconds: 30);

  final DateTime Function() _now;

  Cs2DeathWatch({DateTime Function()? now}) : _now = now ?? DateTime.now;

  bool _dead = false;
  bool _seenAlive = false;
  DateTime? _lastPost;

  /// Whether the last post said you are dead.
  bool get dead => _dead;

  /// Whether you are dead at [now]: [dead], unless CS2 has gone quiet.
  bool deadAt(DateTime now) {
    final last = _lastPost;
    if (!_dead || last == null) return false;
    return now.difference(last) < silence;
  }

  /// Forgets everything: alive, and not seen alive this round.
  void forget() {
    _dead = false;
    _seenAlive = false;
    _lastPost = null;
  }

  /// Takes one post and answers whether you are dead now.
  bool read(Map<String, Object?> post) {
    _lastPost = _now();
    _dead = _deadIn(post);
    return _dead;
  }

  bool _deadIn(Map<String, Object?> post) {
    final mapPhase = _field(post['map'], 'phase');
    final roundPhase = _field(post['round'], 'phase');
    if (mapPhase != 'live' || roundPhase != 'live') {
      _seenAlive = false;
      return false;
    }
    final player = post['player'];
    final provider = _field(post['provider'], 'steamid');
    final shown = _field(player, 'steamid');
    if (player is! Map || provider == null || shown == null) return false;
    if (shown != provider) return _seenAlive;
    final state = player['state'];
    final health = state is Map ? state['health'] : null;
    if (health is! num) return false;
    if (health > 0) {
      _seenAlive = true;
      return false;
    }
    return true;
  }

  static String? _field(Object? section, String key) {
    if (section is! Map) return null;
    final value = section[key];
    return value is String ? value : null;
  }
}
