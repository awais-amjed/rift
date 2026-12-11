import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/message_cache_slot.dart';
import '../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../logic/cubits/dm/dm_cubit.dart';
import '../../../../logic/cubits/server/server_cubit.dart';

/// What a conversation is called in search: on a result, once the search
/// looks wider than one conversation, and on the first chip. `#channel`, or a
/// DM by the other person's name, with the server's name after it when
/// [withServer].
///
/// Read from what the app already lists. A DM whose person is not in the
/// list loaded now says only that it is a DM.
String? conversationLabel(
  BuildContext context,
  MessageCacheSlot slot, {
  required bool withServer,
}) {
  if (slot.peerId case final peer? when slot.isCentral) {
    final name = context
        .read<CentralDmCubit>()
        .state
        .conversations
        .where((c) => c.peerId == peer)
        .firstOrNull
        ?.peerName;
    return name == null ? 'Rift DM' : 'Rift DM with $name';
  }
  final place = slot.server;
  if (place == null) return null;
  final server = context
      .read<ServerCubit>()
      .state
      .servers
      .where(
        (s) => s.id == place.serverId && s.supabaseUrl == place.supabaseUrl,
      )
      .firstOrNull;
  final String what;
  if (slot.channelId case final channelId?) {
    final name = server?.channels
        .where((c) => c.id == channelId)
        .firstOrNull
        ?.name;
    what = name == null ? 'A channel' : '#$name';
  } else {
    final dms = context.read<DmCubit>();
    final name = dms.serverId == place.serverId
        ? dms.state.conversations
              .where((c) => c.peerId == slot.peerId)
              .firstOrNull
              ?.peerName
        : null;
    what = name == null ? 'DM' : 'DM with $name';
  }
  return withServer && server != null ? '$what · ${server.name}' : what;
}
