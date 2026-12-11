import 'package:equatable/equatable.dart';

import '../changes_unavailable.dart';
import 'message_cache_slot.dart';

/// One message a server says was deleted, and where it was.
typedef DeletedMessage = ({MessageCacheSlot slot, int id});

/// A row edited since a device last asked, in the shape the chat reads
/// answer, and the conversation it is in.
typedef EditedRow = ({MessageCacheSlot slot, Map<String, dynamic> row});

/// What a server (`message_changes_since`) or central (`dm_changes_since`)
/// says changed since a device last asked, for its search index to follow
/// (`docs/message-search/DESIGN.md`, *Keeping it true*).
class MessageChanges extends Equatable {
  /// The time to ask from next: a few minutes behind the server's clock, so a
  /// delete committed during the read is still ahead of it.
  final DateTime now;

  /// The device asked for the first time, or from further back than the log
  /// keeps: the deletes are not listed, and what it holds is checked by id.
  final bool stale;

  final List<DeletedMessage> deleted;

  /// Another page of deletes follows, asked for from [last].
  final bool more;
  final int last;

  /// Each conversation's oldest message the server still has; anything older
  /// that a device holds was removed by retention or the history cap. Null
  /// for a conversation with nothing left. Sent with the first page only.
  final Map<MessageCacheSlot, int?> oldest;

  /// Whether [oldest] lists the DM conversations, so that one a device holds
  /// and does not find there has nothing left: retention emptied it, and its
  /// head went with its last message. Central lists them always; a server
  /// only while its DMs have a retention or a cap, and says so since 090.
  final bool dmsListed;

  const MessageChanges({
    required this.now,
    required this.stale,
    required this.deleted,
    required this.more,
    required this.last,
    required this.oldest,
    this.dmsListed = false,
  });

  /// A server's answer: a channel's entries carry `channel_id`, a DM's
  /// `peer_id`.
  factory MessageChanges.fromJson(
    Map<String, dynamic> json, {
    required String supabaseUrl,
    required String serverId,
  }) => _parse(json, dmsListed: json['dms_listed'] == true, (entry) {
    final channelId = entry['channel_id'] as String?;
    return channelId != null
        ? MessageCacheSlot.channel(
            supabaseUrl: supabaseUrl,
            serverId: serverId,
            channelId: channelId,
          )
        : MessageCacheSlot.serverDm(
            supabaseUrl: supabaseUrl,
            serverId: serverId,
            peerId: entry['peer_id'] as String,
          );
  });

  /// Central's answer, all of it DMs.
  factory MessageChanges.fromCentralJson(Map<String, dynamic> json) => _parse(
    json,
    dmsListed: true,
    (entry) => MessageCacheSlot.centralDm(peerId: entry['peer_id'] as String),
  );

  static MessageChanges _parse(
    Map<String, dynamic> json,
    MessageCacheSlot Function(Map<String, dynamic> entry) slotOf, {
    required bool dmsListed,
  }) {
    List<Map<String, dynamic>> list(String key) =>
        (json[key] as List? ?? const []).cast<Map<String, dynamic>>();
    return MessageChanges(
      now: DateTime.parse(json['now'] as String).toUtc(),
      stale: json['stale'] == true,
      deleted: [
        for (final e in list('deleted'))
          (slot: slotOf(e), id: (e['id'] as num).toInt()),
      ],
      more: json['more'] == true,
      last: (json['last'] as num?)?.toInt() ?? 0,
      oldest: {
        for (final e in list('oldest')) slotOf(e): (e['id'] as num?)?.toInt(),
      },
      dmsListed: dmsListed,
    );
  }

  /// [next], the following page, folded in: its deletes added, and this
  /// page's time and oldest ids kept, since those came with the first.
  MessageChanges followedBy(MessageChanges next) => MessageChanges(
    now: now,
    stale: stale,
    deleted: [...deleted, ...next.deleted],
    more: next.more,
    last: next.last,
    oldest: oldest,
    dmsListed: dmsListed,
  );

  /// Every page, from [page] asked with each `after` in turn: the first
  /// page's time and oldest ids, every page's deletes. Null when the first
  /// page is null (a server without the call).
  static Future<MessageChanges?> collect(
    Future<MessageChanges?> Function(int after) page,
  ) async {
    final first = await page(0);
    if (first == null) return null;
    var all = first;
    while (all.more) {
      final next = await page(all.last);
      // A page that does not move on would be asked for forever, and one
      // that stops short leaves deletes unheard: either way, not caught up.
      if (next == null || next.last <= all.last) {
        throw const ChangesUnavailable('a page of deletes did not follow');
      }
      all = all.followedBy(next);
    }
    return all;
  }

  /// Every row edited since [since], from [page] asked with the last row's
  /// `edited_at` (the server's own text) and id until a page comes back
  /// short.
  static Future<List<Map<String, dynamic>>> collectEdits(
    DateTime since,
    Future<List<Map<String, dynamic>>> Function(String since, int afterId)
    page, {
    required int limit,
  }) async {
    final rows = <Map<String, dynamic>>[];
    var from = since.toUtc().toIso8601String();
    var afterId = 0;
    while (true) {
      final next = await page(from, afterId);
      rows.addAll(next);
      if (next.length < limit) return rows;
      from = next.last['edited_at'] as String;
      afterId = (next.last['id'] as num).toInt();
    }
  }

  @override
  List<Object?> get props => [
    now,
    stale,
    deleted,
    more,
    last,
    oldest,
    dmsListed,
  ];
}
