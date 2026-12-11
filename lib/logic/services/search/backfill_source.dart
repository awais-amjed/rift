import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_cache_slot.dart';

/// One page of a conversation, in the order the server gives it: newest
/// first going back, oldest first going forward.
typedef BackfillPage = ({List<Map<String, dynamic>> rows, bool hasMore});

/// A conversation this device can read, with its newest message id where the
/// list that named it says (a DM conversation's row does; a channel's does
/// not).
typedef BackfillConversation = ({MessageCacheSlot slot, int? newest});

/// One server's, or central's, side of the background download: the same
/// reads the chat makes, and rows opened as the chat opens them.
abstract class BackfillSource {
  List<String> get scopes;

  /// Every conversation this device can read there.
  Future<List<BackfillConversation>> conversations();

  /// [limit] rows before [beforeId] (newest first, from the newest with
  /// neither) or after [afterId] (oldest first). Throws on a refusal.
  Future<BackfillPage> page(
    MessageCacheSlot slot, {
    int? beforeId,
    int? afterId,
    required int limit,
  });

  /// The rows of [ids] that still exist.
  Future<List<Map<String, dynamic>>> rowsByIds(
    MessageCacheSlot slot,
    List<int> ids,
  );

  Future<List<ChatMessage>> decryptPage(
    MessageCacheSlot slot,
    List<Map<String, dynamic>> rows,
  );
}

/// Where the download finds its sources: null for a server no longer on the
/// list, or for central with nobody signed in.
abstract class BackfillSources {
  BackfillSource? backfillServer(String serverId);
  BackfillSource? backfillCentral();

  /// The source [slot] belongs to.
  BackfillSource? backfillFor(MessageCacheSlot slot);
}
