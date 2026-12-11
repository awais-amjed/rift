import 'package:equatable/equatable.dart';

import 'message_cache_slot.dart';

/// One result of a search, newest first by [rowId].
class SearchHit extends Equatable {
  /// What [snippet] puts round a match, so a row can mark it. Control
  /// characters, which message text never carries into the index's snippet.
  static const String markStart = '\u0002';
  static const String markEnd = '\u0003';

  final MessageCacheSlot slot;
  final int messageId;
  final String? senderId;
  final String senderName;
  final DateTime createdAt;

  /// A piece of the text round the match, the match between [markStart] and
  /// [markEnd].
  final String snippet;

  /// The server no longer has it: removed by retention or a history cap, so
  /// only this device does.
  final bool onlyHere;
  final bool unencrypted;

  /// The index's own order: the next page asks for rows below it.
  final int rowId;

  const SearchHit({
    required this.slot,
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.createdAt,
    required this.snippet,
    required this.onlyHere,
    required this.unencrypted,
    required this.rowId,
  });

  @override
  List<Object?> get props => [
    slot,
    messageId,
    senderId,
    senderName,
    createdAt,
    snippet,
    onlyHere,
    unencrypted,
    rowId,
  ];
}
