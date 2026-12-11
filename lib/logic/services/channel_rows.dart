import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../data/classes/chat_message.dart';
import '../../data/classes/message_body.dart';
import '../helper_methods.dart';
import 'pin_ops.dart';
import 'plain_rows.dart';
import 'poll_ops.dart';
import 'reaction_ops.dart';
import 'sealed_open.dart';

/// What a channel's envelope rows become: the open channel's page, its saved
/// copy, and search's catch-up and download (`SearchCatchUp`), which open rows
/// with no chat open. One path, so search can never hold a row the chat would
/// not have shown.
///
/// Three outcomes, and keeping them apart is the whole job:
///
///   * **opened** — decrypted and signature-verified, or never sealed at all
///     (key_version 0, a webhook);
///   * **locked** — sealed under a key version this device does not hold,
///     or holds wrong: it verifies and then does not open ([openSealed]).
///     Rendered as a placeholder. Usually nothing is wrong; nobody has
///     wrapped for us yet, and it will open when they do;
///   * **dropped** — the signature does not verify, or the sender's key is
///     gone so it cannot be verified at all. A forged or tampered message is
///     never rendered, and never hinted at either.
///
/// The middle one used to share a line with the last, which is why a member
/// waiting on a key opened a busy channel and found an empty room. See
/// ARCHITECTURE.md §4, *Three things a client can do with a row*.
abstract final class ChannelRows {
  /// Opens [rows] of [channelId] under [keys], by version, keeping their
  /// order. No lookups, so a saved copy can be drawn without asking the
  /// server anything.
  static Future<List<ChatMessage>> open(
    CryptoRepository crypto,
    String channelId,
    List<Map<String, dynamic>> rows,
    Map<int, Uint8List> keys, {
    required String? localUserId,
    required bool plainChannel,
  }) async {
    final result = <ChatMessage>[];

    for (final row in rows) {
      final keyVersion = row['key_version'] as int;

      // Version 0 is a body that was never sealed — today, only a webhook.
      // There is no key to look up and no signature to check,
      // so it must branch out before any of the envelope machinery below, which
      // would drop it for being unopenable and unsigned.
      //
      // Whether it can be *trusted* is not answered here and is not meant to
      // be: it is rendered with its origin shown, and the badge is what says
      // the server could read it. See BOTS.md §3.
      if (keyVersion == 0) {
        // Guarded like the sealed branch below, and for the reason that branch
        // has always been: **one row must never cost the channel.** A single
        // message with a shape this build did not expect used to throw out of
        // here and leave the room stuck on its spinner — no list, no error,
        // nothing to retry.
        try {
          final plain = await PlainRows.open(
            crypto,
            row,
            channelId: channelId,
            localUserId: localUserId,
            plainChannel: plainChannel,
          );
          if (plain != null) result.add(plain);
        } catch (e) {
          HelperMethods.printDebug('[Chat] dropped row ${row['id']}: $e');
        }
        continue;
      }

      // No key to verify *against* — the sender's row is gone. That is a
      // verification failure like any other and stays dropped.
      final senderKeyB64 = row['sender_public_key'] as String?;
      if (senderKeyB64 == null) continue;

      // No key for this *version*: ordinary, temporary, and not the message's
      // fault. See [ChatMessage.isLocked] for why this must not share a branch
      // with a bad signature.
      final key = keys[keyVersion];
      if (key == null) {
        result.add(locked(row, localUserId));
        continue;
      }

      try {
        final opened = await openSealed(
          crypto,
          envelope: MessageEnvelope.fromJson(row),
          messageKey: key,
          senderPublicKey: CryptoRepository.fromBase64(senderKeyB64),
          contextId: channelId,
        );
        if (opened.outcome == SealedOutcome.dropped) {
          HelperMethods.printDebug(
            '[Chat] dropped message ${row['id']}: bad signature',
          );
          continue;
        }
        if (opened.outcome == SealedOutcome.locked) {
          result.add(locked(row, localUserId));
          continue;
        }
        final body = MessageBody.decode(opened.plaintext!).keptTo(channelId);
        result.add(
          ChatMessage(
            id: '${row['id']}',
            authorId: row['sender_id'] as String,
            authorName: row['sender_name'] as String? ?? 'Unknown',
            authorAvatarPath: row['sender_avatar_path'] as String?,
            text: body.text,
            attachments: body.attachments,
            preview: body.preview,
            replyToId: body.replyToId,
            forwarded: body.forwarded,
            sentAt: DateTime.parse(row['created_at'] as String),
            isMine: row['sender_id'] == localUserId,
            editedAt: DateTime.tryParse('${row['edited_at']}'),
            reactions: ReactionOps.fromRow(row),
            poll: PollOps.fromRow(row, body.poll),
            pinnedAt: PinOps.pinnedAtOf(row),
            mentionsAll: row['mentions_all'] == true,
          ),
        );
      } catch (e) {
        HelperMethods.printDebug('[Chat] dropped message ${row['id']}: $e');
      }
    }
    return result;
  }

  /// A message we can see but not open, rendered as its own kind of row.
  ///
  /// Everything here comes from columns the server already stores in the clear,
  /// so showing it reveals nothing a member without the key could not read off
  /// the table themselves. What it buys is a channel that looks like what it
  /// is: forty messages you cannot read yet, rather than an empty room.
  static ChatMessage locked(Map<String, dynamic> row, String? localUserId) =>
      ChatMessage(
        id: '${row['id']}',
        authorId: row['sender_id'] as String? ?? '',
        authorName: row['sender_name'] as String? ?? 'Unknown',
        authorAvatarPath: row['sender_avatar_path'] as String?,
        text: '',
        sentAt: DateTime.parse(row['created_at'] as String),
        isMine: row['sender_id'] == localUserId,
        editedAt: DateTime.tryParse('${row['edited_at']}'),
        isLocked: true,
        pinnedAt: PinOps.pinnedAtOf(row),
      );
}
