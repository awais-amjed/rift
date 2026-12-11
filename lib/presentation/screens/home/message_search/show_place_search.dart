import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/message_cache_slot.dart';
import '../../../../data/enums/home_surface.dart';
import '../../../../logic/cubits/app/app_cubit.dart';
import '../../../../logic/cubits/server/server_cubit.dart';
import '../../../../logic/services/search/search_query.dart';
import '../../../../logic/services/search/search_support.dart';
import '../../../common/chat/search/search_scope_chips.dart';
import '../../../common/chat/search/show_message_search.dart';
import '../../../common/server_scope.dart';
import 'conversation_label.dart';
import 'open_search_hit.dart';

/// Open search from the quick switcher, with [words] already in the field:
/// over the server on screen, or on Home over the Rift DMs, and then over
/// everything this device keeps.
///
/// From a place rather than a conversation, so there is no conversation to
/// start in, and nothing on screen for the panel to hang from: on a desktop
/// it opens where the switcher was.
Future<void> showPlaceSearch(BuildContext context, String words) async {
  final onHome =
      context.read<AppCubit>().state.surface == HomeSurface.centralDms;
  final server = onHome
      ? null
      : context.read<ServerCubit>().state.serverOn(ServerScope.readId(context));
  final place = server == null
      ? null
      : (supabaseUrl: server.supabaseUrl, serverId: server.id);
  final choices = <SearchScopeChoice>[
    if (place != null)
      (
        label: 'This server',
        scope: SearchScope.scopes(
          MessageCacheSlot.scopesOfServer(place.supabaseUrl, place.serverId),
        ),
      ),
    if (onHome)
      (
        label: 'Rift DMs',
        scope: const SearchScope.scopes([MessageCacheSlot.centralScope]),
      ),
    (label: 'Everywhere', scope: const SearchScope.everything()),
  ];
  final needsUpdate =
      place != null &&
      await SearchSupport.instance.refuses(
        MessageCacheSlot.serverScope(place.supabaseUrl, place.serverId),
      );
  if (!context.mounted) return;
  final app = Navigator.of(context, rootNavigator: true).context;
  await showMessageSearch(
    context,
    choices: choices,
    words: words,
    centred: true,
    whereOf: (hit) => conversationLabel(
      app,
      hit.slot,
      withServer: hit.slot.server != place && !hit.slot.isCentral,
    ),
    onOpen: (hit) {
      if (app.mounted) openSearchHit(app, hit);
    },
    needsUpdate: needsUpdate,
  );
}
