import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../logic/cubits/channel_chat/channel_chat_cubit.dart';
import '../../../../logic/cubits/dm/dm_cubit.dart';
import '../../../../logic/cubits/message_search/message_search_cubit.dart';
import '../../../../logic/cubits/server/server_cubit.dart';
import '../../../../logic/helper_methods.dart';
import '../../../../logic/services/message_around.dart';
import '../../../../logic/services/search/search_index.dart';
import '../../../common/chat/only_here_message_view.dart';
import '../open_conversation.dart';

/// Go to a search result: its conversation, opened at the message.
///
/// One only this device has is shown on its own, since there is nothing on
/// the server to open. One that turns out to be gone is taken off the list,
/// and the index has already been put right by the jump (`AroundOutcome`).
Future<void> openSearchHit(BuildContext context, SearchHit hit) async {
  if (hit.onlyHere) return showOnlyHereMessage(context, hit);
  final slot = hit.slot;
  final id = '${hit.messageId}';
  final AroundOutcome outcome;

  if (slot.peerId case final peer? when slot.isCentral) {
    if (!await openCentralDm(context, peer) || !context.mounted) {
      return _couldNotOpen();
    }
    outcome = await context.read<CentralDmCubit>().openAt(id);
  } else {
    final place = slot.server;
    final server = place == null
        ? null
        : context
              .read<ServerCubit>()
              .state
              .servers
              .where(
                (s) =>
                    s.id == place.serverId &&
                    s.supabaseUrl == place.supabaseUrl,
              )
              .firstOrNull;
    final target = slot.channelId ?? slot.peerId;
    if (server == null || target == null) return _couldNotOpen();
    final channel = slot.channelId != null;
    final opened = await openServerConversation(
      context,
      serverId: server.id,
      channel: channel,
      targetId: target,
    );
    if (!opened || !context.mounted) return _couldNotOpen();
    outcome = channel
        ? await context.read<ChannelChatCubit>().openAt(id)
        : await context.read<DmCubit>().openAt(id);
  }
  if (!context.mounted) return;

  switch (outcome) {
    case AroundOutcome.shown:
      return;
    case AroundOutcome.deleted:
      context.read<MessageSearchCubit>().drop(hit);
      HelperMethods.showToast(
        title: 'Message deleted',
        description: 'That message was deleted.',
      );
    case AroundOutcome.pastHistory:
      context.read<MessageSearchCubit>().drop(hit);
      // Kept as only on this device, unless the server's owner chose that
      // devices remove what it removes.
      final kept = await SearchIndex.instance.textOf(slot, hit.messageId);
      if (!context.mounted) return;
      if (kept != null) {
        return showOnlyHereMessage(context, hit);
      }
      HelperMethods.showToast(
        title: 'No longer on the server',
        description: 'The server has removed that message.',
      );
    case AroundOutcome.unshown:
    case AroundOutcome.failed:
      _couldNotOpen();
  }
}

void _couldNotOpen() => HelperMethods.showToast(
  title: 'Couldn’t open that message',
  description: 'Try again in a moment.',
);
