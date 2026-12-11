import 'package:equatable/equatable.dart';

import 'chat_message.dart';
import 'message_cache_slot.dart';

/// One message as the search index keeps it: enough to find it and draw a
/// result row, never enough to rebuild the message. No ciphertext, keys,
/// signatures, reactions or quotes (`docs/message-search/DESIGN.md`).
class SearchDoc extends Equatable {
  final MessageCacheSlot slot;

  /// The server's id for the message, unique within [slot].
  final int messageId;

  /// Null for a message no member sent: a webhook's, or a server notice.
  final String? senderId;
  final String senderName;
  final DateTime createdAt;
  final DateTime? editedAt;

  /// The searchable lines, or empty while [locked].
  final String text;

  /// Sent in the clear (a webhook, a plain channel), so a result is badged as
  /// the chat badges it.
  final bool unencrypted;

  /// Sealed under a key this device does not hold yet. Kept by id so the row
  /// is filled in when the key arrives.
  final bool locked;

  const SearchDoc({
    required this.slot,
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.createdAt,
    required this.editedAt,
    required this.text,
    required this.unencrypted,
    required this.locked,
  });

  /// [m] as decrypted and verified by the chat's own open-or-lock-or-drop
  /// path, so a dropped (forged) row never gets here. Null for a message the
  /// server has not stored yet, which has no id of its own.
  ///
  /// The text is the body, a forwarded message's body, each attachment's file
  /// name, the link preview's title and address, and a poll's question and
  /// options, one per line.
  static SearchDoc? fromMessage(ChatMessage m, MessageCacheSlot slot) {
    if (m.isPending) return null;
    final id = int.tryParse(m.id);
    if (id == null) return null;
    final lines = m.isLocked
        ? const <String>[]
        : <String?>[
            m.text,
            m.forwarded?.text,
            for (final a in m.attachments) a.name,
            for (final a in m.forwarded?.attachments ?? const []) a.name,
            m.preview?.title,
            m.preview?.url,
            m.poll?.question,
            ...?m.poll?.options,
          ].whereType<String>().map((l) => l.trim()).where((l) => l.isNotEmpty);
    return SearchDoc(
      slot: slot,
      messageId: id,
      senderId: m.authorId.isEmpty ? null : m.authorId,
      senderName: m.authorName,
      createdAt: m.sentAt,
      editedAt: m.editedAt,
      text: lines.join('\n'),
      unencrypted: !m.isEncrypted,
      locked: m.isLocked,
    );
  }

  @override
  List<Object?> get props => [
    slot,
    messageId,
    senderId,
    senderName,
    createdAt,
    editedAt,
    text,
    unencrypted,
    locked,
  ];
}
