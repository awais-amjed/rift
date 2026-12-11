import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../logic/cubits/vault/vault_cubit.dart';
import '../../../logic/services/app_window.dart';
import '../../../logic/services/host_platform.dart';
import '../../../logic/services/notification_ids.dart';
import '../../../logic/services/notification_service.dart';
import 'open_conversation.dart';

/// Takes a press on a message notification to the conversation it is about.
///
/// A notification is only ever posted while the window is out of sight, so
/// the press is first of all a request to come back: on a desktop the window
/// is shown and brought forward even when there is nothing to open. Before
/// this, a press did nothing at all — the window stayed minimised or in the
/// tray, and the person had to find it themselves.
class ConversationNotificationRouter extends StatefulWidget {
  final Widget child;

  const ConversationNotificationRouter({super.key, required this.child});

  @override
  State<ConversationNotificationRouter> createState() =>
      _ConversationNotificationRouterState();
}

class _ConversationNotificationRouterState
    extends State<ConversationNotificationRouter> {
  StreamSubscription<ConversationNotificationPayload?>? _presses;

  @override
  void initState() {
    super.initState();
    _presses = NotificationService.instance.messagePresses.listen(_handle);
    final early = NotificationService.instance.takeUnclaimedPress();
    if (early != null) unawaited(_handleOnceUnlocked(early.target));
    unawaited(
      NotificationService.instance.takeLaunchMessagePress().then((launch) {
        if (launch != null && mounted) {
          unawaited(_handleOnceUnlocked(launch.target));
        }
      }),
    );
  }

  /// A press that started Rift (Windows starts it to deliver one, and on a
  /// phone it is the launch's own) lands before the vault has opened, and a channel opened then fails as locked:
  /// its key cannot be unwrapped without the seed. So that one waits for it.
  Future<void> _handleOnceUnlocked(
    ConversationNotificationPayload? target,
  ) async {
    final vault = context.read<VaultCubit>();
    if (vault.state.masterSeed == null) {
      await vault.stream.firstWhere((s) => s.masterSeed != null);
    }
    if (mounted) await _handle(target);
  }

  @override
  void dispose() {
    unawaited(_presses?.cancel());
    super.dispose();
  }

  Future<void> _handle(ConversationNotificationPayload? target) async {
    if (HostPlatform.isDesktop) {
      AppWindow.showAndFocus();
    }
    if (target == null || !mounted) return;
    if (target.isCentralDm) {
      await _openCentralDm(target.targetId);
    } else {
      await _openOnServer(target);
    }
  }

  Future<void> _openOnServer(ConversationNotificationPayload target) =>
      openServerConversation(
        context,
        serverId: target.serverId,
        channel: target.isChannel,
        targetId: target.targetId,
      );

  Future<void> _openCentralDm(String peerId) => openCentralDm(context, peerId);

  @override
  Widget build(BuildContext context) => widget.child;
}
