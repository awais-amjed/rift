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
/// A DM waits for its server's list first, and is opened from it: the list
/// has the key the conversation needs.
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
  if (!context.mounted) return false;
  final conversation = dms.state.conversations
      .where((c) => c.peerId == targetId)
      .firstOrNull;
  context.read<CentralDmCubit>().closeConversation();
  if (conversation != null) {
    await dms.openConversation(
      peerId: conversation.peerId,
      peerName: conversation.peerName,
      peerChatKey: conversation.peerChatPublicKey,
    );
  }
  app.setSurface(HomeSurface.serverDms);
  return conversation != null;
}

/// Open a central conversation from anywhere. Opened from the list, which
/// has the keys the conversation needs; on a cold start it is still empty,
/// so this waits for its first page, as a server DM waits for its server's.
Future<bool> openCentralDm(BuildContext context, String peerId) async {
  final dms = context.read<CentralDmCubit>();
  context.read<AppCubit>().setSurface(HomeSurface.centralDms);
  await dms.listed();
  if (!context.mounted) return false;
  final conversation = dms.state.conversations
      .where((c) => c.peerId == peerId)
      .firstOrNull;
  if (conversation == null) return false;
  await openCentralConversation(context, conversation);
  return true;
}
