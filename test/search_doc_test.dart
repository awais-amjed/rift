import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/attachment.dart';
import 'package:rift/data/classes/chat_message.dart';
import 'package:rift/data/classes/link_preview.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/poll.dart';
import 'package:rift/data/classes/search_doc.dart';

final _slot = MessageCacheSlot.centralDm(peerId: 'p1');

ChatMessage _msg({
  String id = '42',
  String text = 'hello',
  bool locked = false,
  bool encrypted = true,
  List<Attachment> attachments = const [],
  LinkPreview? preview,
  Poll? poll,
  String authorId = 'u1',
}) => ChatMessage(
  id: id,
  authorId: authorId,
  authorName: 'Ann',
  text: text,
  sentAt: DateTime.utc(2026, 12, 1, 10),
  isMine: false,
  isLocked: locked,
  isEncrypted: encrypted,
  attachments: attachments,
  preview: preview,
  poll: poll,
);

Attachment _file(String name) => Attachment(
  id: name,
  kind: AttachmentKind.file,
  name: name,
  mime: 'application/octet-stream',
  size: 1,
  storagePath: 's/$name',
  keyB64: 'k',
  nonceB64: 'n',
);

void main() {
  test('the text is body, files, link title and address, poll, in order', () {
    final doc = SearchDoc.fromMessage(
      _msg(
        text: 'look',
        attachments: [_file('a.pdf'), _file('b.png')],
        preview: const LinkPreview(url: 'https://x.test/p', title: 'X page'),
        poll: Poll(
          question: 'Lunch?',
          options: const ['Yes', '', 'No'],
          multiple: false,
          closesAt: DateTime.utc(2027),
        ),
      ),
      _slot,
    )!;
    expect(
      doc.text,
      'look\na.pdf\nb.png\nX page\nhttps://x.test/p\nLunch?\nYes\nNo',
    );
    expect(doc.messageId, 42);
    expect(doc.senderId, 'u1');
    expect(doc.senderName, 'Ann');
    expect(doc.createdAt, DateTime.utc(2026, 12, 1, 10));
    expect(doc.locked, isFalse);
    expect(doc.unencrypted, isFalse);
  });

  test('a locked message keeps its place with no text', () {
    final doc = SearchDoc.fromMessage(
      _msg(text: 'secret', locked: true),
      _slot,
    )!;
    expect(doc.locked, isTrue);
    expect(doc.text, isEmpty);
  });

  test('a message nobody sent has no sender id, and an open one says so', () {
    final doc = SearchDoc.fromMessage(
      _msg(authorId: '', encrypted: false),
      _slot,
    )!;
    expect(doc.senderId, isNull);
    expect(doc.unencrypted, isTrue);
  });

  test('a pending or local message is not indexed', () {
    expect(SearchDoc.fromMessage(_msg(id: 'pending-1'), _slot), isNull);
    expect(SearchDoc.fromMessage(_msg(id: ''), _slot), isNull);
  });
}
