import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/enums/home_surface.dart';
import '../../../logic/cubits/app/app_cubit.dart';
import '../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../logic/cubits/channel_chat/channel_chat_cubit.dart';
import '../../../logic/cubits/dm/dm_cubit.dart';
import '../../../logic/cubits/server/server_cubit.dart';
import 'dms/open_central_conversation.dart';

/// Open a channel or a DM on a server from anywhere in the app — a pressed
/// notification, a search result — selecting the server and the surface it
/// is on. Answers whether it opened: false when the server or the person is
/// no longer listed.
///
/// A DM waits for its server's list first, and is opened from it, or from
/// the person's member row when the list does not hold them: either has the
/// key the conversation needs.
Future<bool> openServerConversation(
  BuildContext context, {
  required String serverId,
  required bool channel,
  required String targetId,
}) async {
  final servers = context.read<ServerCubit>();
  final dms = context.read<DmCubit>();
  final app = context.read<AppCubit>();
  final chat = context.read<ChannelChatCubit>();
  final central = context.read<CentralDmCubit>();

  final server = servers.state.servers
      .where((s) => s.id == serverId)
      .firstOrNull;
  if (server == null) return false;
  if (servers.state.selectedServerId != server.id) {
    servers.selectServer(server);
  }
  if (!context.mounted) return false;

  if (channel) {
    app.setSurface(HomeSurface.server);
    await chat.openChannel(server.id, targetId);
    return true;
  }

  await dms.listedFor(server.id);
  // Past the listed page too: a search result can name anybody.
  final peer = await dms.peerToOpen(targetId);
  if (!context.mounted) return false;
  central.closeConversation();
  if (peer != null) {
    await dms.openConversation(
      peerId: targetId,
      peerName: peer.name,
      peerChatKey: peer.chatKey,
    );
  }
  app.setSurface(HomeSurface.serverDms);
  return peer != null;
}

/// Open a central conversation from anywhere. Opened from the list, which
/// has the keys the conversation needs, or from its row read on its own; on
/// a cold start the list is still empty, so this waits for its first page,
/// as a server DM waits for its server's.
Future<bool> openCentralDm(BuildContext context, String peerId) async {
  final dms = context.read<CentralDmCubit>();
  context.read<AppCubit>().setSurface(HomeSurface.centralDms);
  await dms.listed();
  // Past the listed page too: a search result can name anybody.
  final conversation = await dms.conversationWith(peerId);
  if (conversation == null || !context.mounted) return false;
  await openCentralConversation(context, conversation);
  return true;
}
