import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/message_cache_slot.dart';
import '../../../../logic/services/search/search_query.dart';
import '../../../../logic/services/search/search_support.dart';
import '../../../common/chat/search/search_scope_chips.dart';
import '../../../common/chat/search/show_message_search.dart';
import 'conversation_label.dart';
import 'open_search_hit.dart';

/// Open search from a conversation's header: [slot] is the conversation,
/// [label] what its chip says (the person's name; a channel's `#name` is
/// looked up when none is given).
///
/// It widens to the conversation's server, or for a Rift DM to every Rift
/// DM, and then to everything this device keeps.
///
/// A result is opened from the app's navigator, not from the conversation:
/// one in another kind of conversation (a channel's search finding a Rift
/// DM) swaps this conversation's view out while it opens.
Future<void> showConversationSearch(
  BuildContext context,
  BuildContext anchor, {
  required MessageCacheSlot slot,
  String? label,
}) async {
  final place = slot.server;
  final choices = <SearchScopeChoice>[
    (
      label: label ?? conversationLabel(context, slot, withServer: false) ?? '',
      scope: SearchScope.conversation(slot),
    ),
    if (place != null)
      (
        label: 'This server',
        scope: SearchScope.scopes(
          MessageCacheSlot.scopesOfServer(place.supabaseUrl, place.serverId),
        ),
      ),
    if (slot.isCentral)
      (
        label: 'Rift DMs',
        scope: const SearchScope.scopes([MessageCacheSlot.centralScope]),
      ),
    (label: 'Everywhere', scope: const SearchScope.everything()),
  ];
  final needsUpdate =
      place != null && await SearchSupport.instance.refuses(slot.scope);
  if (!anchor.mounted || !context.mounted) return;
  final app = Navigator.of(context, rootNavigator: true).context;
  await showMessageSearch(
    anchor,
    choices: choices,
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
