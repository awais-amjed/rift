import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../logic/services/window_focus_service.dart';
import '../../../common/server_context_scope.dart';
import '../../../common/show_custom_dialog.dart';
import 'call_clip_dialog.dart';

/// Opens the trim view for each clip the shortcut took
/// ([LiveKitState.pendingClips]), oldest first, one at a time, while Rift is
/// focused. In the call's server scope, which is where its soundboard is,
/// whichever server is being read.
///
/// A clip taken with Rift in the background opens only if Rift is focused
/// within [openWithin] of the press. Past that it is let go
/// ([LiveKitCubit.takeClip]): it is already among the clips kept on the
/// device, and a trim view that popped up whenever Rift was next opened, an
/// hour after a game, was one nobody was waiting for.
class CallClipOpener extends StatefulWidget {
  static const Duration openWithin = Duration(seconds: 10);

  final Widget child;

  const CallClipOpener({super.key, required this.child});

  @override
  State<CallClipOpener> createState() => _CallClipOpenerState();
}

class _CallClipOpenerState extends State<CallClipOpener> {
  final ValueNotifier<bool> _focus = WindowFocusService.instance.focused;
  bool _showing = false;

  /// The clips already looked at, so each is judged once, on arrival.
  final Set<int> _known = {};

  /// Clips taken with Rift in the background, each let go when its time runs
  /// out unless Rift is focused first.
  final Map<int, Timer> _waiting = {};

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    for (final timer in _waiting.values) {
      timer.cancel();
    }
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.value) return;
    // Back in time: every clip still waiting opens, in turn.
    for (final timer in _waiting.values) {
      timer.cancel();
    }
    _waiting.clear();
    // Told from a window event, which can come from inside a frame: open
    // once it has ended.
    WidgetsBinding.instance.addPostFrameCallback((_) => _openNext());
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _arrived(LiveKitState state) {
    final ids = {for (final clip in state.pendingClips) clip.id};
    _known.retainAll(ids);
    for (final id in ids) {
      if (!_known.add(id) || _focus.value) continue;
      _waiting[id] = Timer(CallClipOpener.openWithin, () {
        _waiting.remove(id);
        if (mounted) context.read<LiveKitCubit>().takeClip(id);
      });
    }
    _openNext();
  }

  void _openNext() {
    if (_showing || !_focus.value || !mounted) return;
    final livekit = context.read<LiveKitCubit>();
    final clip = livekit.state.pendingClips.firstOrNull;
    if (clip == null) return;
    final serverId = livekit.state.callServerId;
    final fromDmCall = livekit.state.dmCall != null;
    livekit.takeClip(clip.id);
    _showing = true;
    unawaited(
      showCustomDialog<void>(
        context: context,
        build: (_) {
          final dialog = CallClipDialog(
            clip: clip,
            fromDmCall: fromDmCall,
            serverId: serverId,
          );
          return serverId == null
              ? dialog
              : ServerContextScope(serverId: serverId, child: dialog);
        },
      ).whenComplete(() {
        _showing = false;
        // The next one, if more were taken meanwhile.
        if (mounted) _openNext();
      }),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<LiveKitCubit, LiveKitState>(
        listenWhen: (before, after) =>
            after.pendingClips.isNotEmpty &&
            before.pendingClips != after.pendingClips,
        listener: (_, state) => _arrived(state),
        child: widget.child,
      );
}
