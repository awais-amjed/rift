import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../data/classes/chat_message.dart';
import '../../data/classes/message_body.dart';
import '../helper_methods.dart';
import 'pin_ops.dart';
import 'reaction_ops.dart';
import 'sealed_open.dart';

/// What a direct message's envelope row becomes, on a server or through
/// central: the open conversation, its list's previews, and search's catch-up
/// and download (`SearchCatchUp`), which open rows with no conversation open.
/// One path, so search can never hold a row the chat would not have shown.
///
/// The same three outcomes as a channel's ([ChannelRows]): no DM key, or one
/// that verifies and does not open, is **locked**; a signature that fails, or
/// no key to check it with, is **dropped** (null).
abstract final class DmRows {
  /// Opens [row] under [key], the DM key with the other person (null when
  /// there is none yet). [senderKey] answers the key that signed it, or null
  /// when there is none to check with. [keptTo], when given, is where the
  /// body's attachments are kept (`MessageBody.keptTo`); [reactions] reads
  /// the row's reactions, which central's DMs have none of.
  static Future<ChatMessage?> open(
    CryptoRepository crypto,
    Map<String, dynamic> row, {
    required Uint8List? key,
    required Future<Uint8List?> Function() senderKey,
    required String contextId,
    required bool isMine,
    required String authorName,
    String? keptTo,
    bool reactions = true,
    String logTag = '[DM]',
  }) async {
    if (key == null) return locked(row, authorName, isMine: isMine);
    try {
      final signedBy = await senderKey();
      if (signedBy == null) return null;
      final opened = await openSealed(
        crypto,
        envelope: MessageEnvelope.fromJson(row),
        messageKey: key,
        senderPublicKey: signedBy,
        contextId: contextId,
      );
      switch (opened.outcome) {
        case SealedOutcome.dropped:
          return null;
        case SealedOutcome.locked:
          return locked(row, authorName, isMine: isMine);
        case SealedOutcome.opened:
      }

      final decoded = MessageBody.decode(opened.plaintext!);
      final body = keptTo == null ? decoded : decoded.keptTo(keptTo);
      return ChatMessage(
        id: '${row['id']}',
        authorId: row['sender_id'] as String,
        authorName: authorName,
        authorAvatarPath: row['sender_avatar_path'] as String?,
        text: body.text,
        attachments: body.attachments,
        preview: body.preview,
        replyToId: body.replyToId,
        forwarded: body.forwarded,
        sentAt: DateTime.parse(row['created_at'] as String),
        isMine: isMine,
        editedAt: DateTime.tryParse('${row['edited_at']}'),
        reactions: reactions ? ReactionOps.fromRow(row) : const [],
        pinnedAt: PinOps.pinnedAtOf(row),
      );
    } catch (e) {
      HelperMethods.printDebug('$logTag dropped message ${row['id']}: $e');
      return null;
    }
  }

  /// A message this device can see but not open — its author and time only,
  /// which the server stores in the clear anyway. See [ChatMessage.isLocked].
  static ChatMessage locked(
    Map<String, dynamic> row,
    String authorName, {
    required bool isMine,
  }) => ChatMessage(
    id: '${row['id']}',
    authorId: row['sender_id'] as String,
    authorName: authorName,
    authorAvatarPath: row['sender_avatar_path'] as String?,
    text: '',
    sentAt: DateTime.parse(row['created_at'] as String),
    isMine: isMine,
    editedAt: DateTime.tryParse('${row['edited_at']}'),
    isLocked: true,
    pinnedAt: PinOps.pinnedAtOf(row),
  );
}
