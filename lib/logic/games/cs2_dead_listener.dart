import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/app/app_cubit.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/running_game/running_game_cubit.dart';
import '../helper_methods.dart';
import '../services/cs2/cs2_config.dart';
import '../services/cs2/cs2_death_watch.dart';
import '../services/cs2/cs2_receiver.dart';

/// Follows CS2 while it matters (#27): you are in a call, you turned "Tell
/// the call when I'm dead" on (Settings → Activity), and CS2 is running. Then it hears
/// CS2's posts on this computer and tells the call through
/// [LiveKitCubit.reportCs2]; otherwise nothing listens.
///
/// You count as reporting only while CS2 is posting, so the mark beside you
/// does not claim a CS2 that was never restarted after the file was written.
class Cs2DeadListener extends StatefulWidget {
  /// CS2's key from the running-game scan (`rust/src/games`).
  static const cs2Key = 'steam:730';

  /// How often silence is checked: CS2 closed or crashed while you were dead
  /// sends nothing more, and that must not keep you muted.
  static const _check = Duration(seconds: 5);

  final Widget child;

  const Cs2DeadListener({super.key, required this.child});

  /// Whether it listens. CS2 runs on Windows and Linux only.
  static bool runs({
    required bool supported,
    required bool inCall,
    required bool report,
    required String? token,
    required List<String> games,
  }) =>
      supported && inCall && report && token != null && games.contains(cs2Key);

  static bool get _supported => Cs2Config.supported;

  @override
  State<Cs2DeadListener> createState() => _Cs2DeadListenerState();
}

class _Cs2DeadListenerState extends State<Cs2DeadListener> {
  late final LiveKitCubit _call = context.read<LiveKitCubit>();
  late final RunningGameCubit _games = context.read<RunningGameCubit>();
  late final AppCubit _app = context.read<AppCubit>();

  final Cs2DeathWatch _watch = Cs2DeathWatch();
  Cs2Receiver? _receiver;
  StreamSubscription<Map<String, Object?>>? _posts;
  Timer? _timer;
  DateTime? _lastPost;

  @override
  void initState() {
    super.initState();
    if (Cs2DeadListener._supported) _sync();
  }

  void _sync() {
    final settings = _app.state.deadPlayers;
    final runs = Cs2DeadListener.runs(
      supported: Cs2DeadListener._supported,
      inCall: _call.state.inCall,
      report: settings.report,
      token: settings.token,
      games: _games.state.keys,
    );
    final token = settings.token;
    if (runs && token != null) {
      if (_receiver?.token == token) return;
      unawaited(_stop());
      unawaited(_start(token));
    } else if (_receiver != null) {
      unawaited(_stop());
    }
  }

  Future<void> _start(String token) async {
    final receiver = Cs2Receiver(
      port: Cs2Config.portFor(Cs2Config.profileSuffix),
      token: token,
    );
    _receiver = receiver;
    _posts = receiver.posts.listen((post) {
      _lastPost = DateTime.now();
      _watch.read(post);
      _tell();
    });
    _timer = Timer.periodic(Cs2DeadListener._check, (_) => _tell());
    await receiver.start();
    if (await Cs2Config.ensure(token)) {
      HelperMethods.printDebug('Cs2: config file written again');
    }
  }

  /// Tells the call where you stand now, and tries the port again if
  /// another program held it.
  void _tell() {
    final receiver = _receiver;
    if (receiver != null && !receiver.listening) unawaited(receiver.start());
    final now = DateTime.now();
    final last = _lastPost;
    final hearing =
        last != null && now.difference(last) < Cs2DeathWatch.silence;
    _call.reportCs2(reporting: hearing, dead: hearing && _watch.deadAt(now));
  }

  /// Everything but the closing happens at once, so a [_start] right after
  /// finds a clean slate.
  Future<void> _stop() async {
    final receiver = _receiver;
    final cancelling = _posts?.cancel();
    _receiver = null;
    _posts = null;
    _timer?.cancel();
    _timer = null;
    _watch.forget();
    _lastPost = null;
    if (!_call.isClosed) _call.reportCs2(reporting: false, dead: false);
    await cancelling;
    await receiver?.stop();
  }

  @override
  void dispose() {
    // Only what was started: where CS2 never runs the cubits were never read,
    // and reading one now would look up a widget that is going away.
    if (_receiver != null) unawaited(_stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Cs2DeadListener._supported) return widget.child;
    return MultiBlocListener(
      listeners: [
        BlocListener<LiveKitCubit, LiveKitState>(
          listenWhen: (before, now) => before.inCall != now.inCall,
          listener: (_, _) => _sync(),
        ),
        BlocListener<RunningGameCubit, RunningGameState>(
          listenWhen: (before, now) =>
              before.isRunning(Cs2DeadListener.cs2Key) !=
              now.isRunning(Cs2DeadListener.cs2Key),
          listener: (_, _) => _sync(),
        ),
        BlocListener<AppCubit, AppState>(
          listenWhen: (before, now) =>
              before.deadPlayers.report != now.deadPlayers.report ||
              before.deadPlayers.token != now.deadPlayers.token,
          listener: (_, _) => _sync(),
        ),
      ],
      child: widget.child,
    );
  }
}
