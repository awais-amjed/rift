import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/common.dart';

import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/search_doc.dart';
import '../../../data/classes/search_hit.dart';
import 'search_query.dart';
import 'search_store_file.dart';

export 'search_query.dart' show SearchBounds, SearchScope, SearchStats;

/// Over the helper budget and one job: the index's schema and every statement
/// run on it, kept together so a query is read beside the tables it uses.
///
/// The message search index: one SQLite3MultipleCiphers database per profile,
/// encrypted whole under a key from the seed, with an FTS5 trigram index over
/// each message's text (`docs/message-search/DESIGN.md`).
///
/// Synchronous, and owned by one isolate (`SearchIndex`), so the UI never
/// waits on it. Nothing here logs: a query, a snippet or a message's text
/// must never reach the app's log.
///
/// A message's row id is its `created_at` in microseconds, nudged up past any
/// row already there, so `ORDER BY id DESC` is newest first however late
/// older history is downloaded, and FTS5 answers "the newest 50 matches"
/// without reading every match.
class SearchStore {
  static const int _schemaVersion = 1;

  final CommonDatabase _db;

  SearchStore._(this._db);

  /// Opens or creates the file at [path]. Throws if [key] does not open it.
  static SearchStore open(String path, Uint8List key) =>
      _start(openSearchFile(path), key, wal: true);

  /// An index in memory, for tests. Unencrypted: the cipher keys files only.
  static SearchStore memory() => _start(openSearchMemory(), null, wal: false);

  static SearchStore _start(
    CommonDatabase db,
    Uint8List? key, {
    required bool wal,
  }) {
    try {
      if (key != null) _key(db, key);
      if (wal) db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA foreign_keys = ON');
      final store = SearchStore._(db);
      store._migrate();
      return store;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  static void _key(CommonDatabase db, Uint8List key) {
    // A raw key: the cipher uses it as it is, where a passphrase would be
    // stretched first, which a key from the seed has no need of (about
    // 20 ms on every open, measured Dec 11).
    final hex = [
      for (final b in key) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    db.execute("PRAGMA key = 'raw:$hex'");
    // The first read is where a wrong key shows: "file is not a database".
    db.select('SELECT count(*) FROM sqlite_master');
  }

  void _migrate() {
    final hasMeta = _db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'meta'",
        )
        .isNotEmpty;
    if (hasMeta && meta('schema') == '$_schemaVersion') return;
    _db.execute('''
      CREATE TABLE IF NOT EXISTS conversations(
        id INTEGER PRIMARY KEY,
        scope TEXT NOT NULL,
        conv TEXT NOT NULL,
        UNIQUE(scope, conv));
      CREATE TABLE IF NOT EXISTS messages(
        id INTEGER PRIMARY KEY,
        conversation INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
        message_id INTEGER NOT NULL,
        sender_id TEXT,
        sender_name TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        edited_at INTEGER,
        only_here INTEGER NOT NULL DEFAULT 0,
        unencrypted INTEGER NOT NULL DEFAULT 0,
        locked INTEGER NOT NULL DEFAULT 0,
        text TEXT NOT NULL,
        UNIQUE(conversation, message_id));
      CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
        text, content='messages', content_rowid='id', tokenize='trigram');
      CREATE TRIGGER IF NOT EXISTS messages_ai AFTER INSERT ON messages BEGIN
        INSERT INTO messages_fts(rowid, text) VALUES (new.id, new.text);
      END;
      CREATE TRIGGER IF NOT EXISTS messages_ad AFTER DELETE ON messages BEGIN
        INSERT INTO messages_fts(messages_fts, rowid, text)
          VALUES ('delete', old.id, old.text);
      END;
      CREATE TRIGGER IF NOT EXISTS messages_au AFTER UPDATE OF text ON messages BEGIN
        INSERT INTO messages_fts(messages_fts, rowid, text)
          VALUES ('delete', old.id, old.text);
        INSERT INTO messages_fts(rowid, text) VALUES (new.id, new.text);
      END;
      CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
    ''');
    setMeta('schema', '$_schemaVersion');
  }

  // ── Writing ────────────────────────────────────────────────

  /// Stores [docs], replacing what is there for the same message, then keeps
  /// each conversation they touch to its newest [keep] (null: everything).
  /// A row put again is one the server still has, so it is no longer only on
  /// this device.
  void put(List<SearchDoc> docs, {required int? keep}) {
    if (docs.isEmpty) return;
    final touched = <int>{};
    _inTransaction(() {
      for (final d in docs) {
        final conv = _conversationId(d.slot, create: true)!;
        touched.add(conv);
        final existing = _db.select(
          'SELECT id, text, locked, edited_at FROM messages '
          'WHERE conversation = ? AND message_id = ?',
          [conv, d.messageId],
        );
        if (existing.isNotEmpty) {
          final row = existing.first;
          // The same message, unedited, come back locked: a key that could
          // not be read this time. What was read before still stands.
          if (d.locked &&
              row['locked'] == 0 &&
              row['edited_at'] == d.editedAt?.microsecondsSinceEpoch) {
            _db.execute('UPDATE messages SET only_here = 0 WHERE id = ?', [
              row['id'],
            ]);
            continue;
          }
          _db.execute(
            'UPDATE messages SET sender_id = ?, sender_name = ?, edited_at = ?, '
            'only_here = 0, unencrypted = ?, locked = ? WHERE id = ?',
            [
              d.senderId,
              d.senderName,
              d.editedAt?.microsecondsSinceEpoch,
              d.unencrypted ? 1 : 0,
              d.locked ? 1 : 0,
              row['id'],
            ],
          );
          if (row['text'] != d.text) {
            _db.execute('UPDATE messages SET text = ? WHERE id = ?', [
              d.text,
              row['id'],
            ]);
          }
          continue;
        }
        var rowId = d.createdAt.microsecondsSinceEpoch;
        while (_db.select('SELECT 1 FROM messages WHERE id = ?', [
          rowId,
        ]).isNotEmpty) {
          rowId++;
        }
        _db.execute(
          'INSERT INTO messages(id, conversation, message_id, sender_id, '
          'sender_name, created_at, edited_at, unencrypted, locked, text) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            rowId,
            conv,
            d.messageId,
            d.senderId,
            d.senderName,
            d.createdAt.microsecondsSinceEpoch,
            d.editedAt?.microsecondsSinceEpoch,
            d.unencrypted ? 1 : 0,
            d.locked ? 1 : 0,
            d.text,
          ],
        );
      }
      if (keep != null) {
        for (final conv in touched) {
          _trim(conv, keep);
        }
      }
    });
  }

  void remove(MessageCacheSlot slot, Iterable<int> ids) {
    final conv = _conversationId(slot);
    if (conv == null) return;
    final all = ids.toList();
    _inTransaction(() {
      for (var i = 0; i < all.length; i += 500) {
        final chunk = all.sublist(i, (i + 500).clamp(0, all.length));
        _db.execute(
          'DELETE FROM messages WHERE conversation = ? AND message_id IN '
          '(${List.filled(chunk.length, '?').join(',')})',
          [conv, ...chunk],
        );
      }
    });
  }

  void dropConversation(MessageCacheSlot slot) => _db.execute(
    'DELETE FROM conversations WHERE scope = ? AND conv = ?',
    [slot.scope, slot.conversation],
  );

  /// Everything kept for [scope], with what the background work noted about
  /// it: `supported:`, `since:` and each conversation's `cursor:`.
  void dropScope(String scope) => _inTransaction(() {
    _db.execute('DELETE FROM conversations WHERE scope = ?', [scope]);
    _db.execute(
      'DELETE FROM meta WHERE key IN (?, ?) '
      'OR substr(key, 1, length(?)) = ?',
      ['supported:$scope', 'since:$scope', 'cursor:$scope|', 'cursor:$scope|'],
    );
  });

  /// Drops the conversations of [scope] not in [keep]: the channels a server
  /// still lists, so a deleted channel, or a private one this member was
  /// taken out of, goes.
  void keepOnly(String scope, List<MessageCacheSlot> keep) {
    final wanted = {
      for (final slot in keep)
        if (slot.scope == scope) slot.conversation,
    };
    _inTransaction(() {
      for (final r in _db.select(
        'SELECT id, conv FROM conversations WHERE scope = ?',
        [scope],
      )) {
        if (wanted.contains(r['conv'])) continue;
        _db.execute('DELETE FROM conversations WHERE id = ?', [r['id']]);
        _db.execute('DELETE FROM meta WHERE key = ?', [
          'cursor:$scope|${r['conv']}',
        ]);
      }
    });
  }

  /// Rows older than [oldestSurviving] were removed by the server's
  /// retention: kept, and labelled as only on this device.
  void markOnlyHere(MessageCacheSlot slot, int oldestSurviving) {
    final conv = _conversationId(slot);
    if (conv == null) return;
    _db.execute(
      'UPDATE messages SET only_here = 1 '
      'WHERE conversation = ? AND message_id < ? AND only_here = 0',
      [conv, oldestSurviving],
    );
  }

  /// As [markOnlyHere], for a server whose owner has devices follow its
  /// retention: those rows go.
  void dropBelow(MessageCacheSlot slot, int oldestSurviving) {
    final conv = _conversationId(slot);
    if (conv == null) return;
    _db.execute(
      'DELETE FROM messages WHERE conversation = ? AND message_id < ?',
      [conv, oldestSurviving],
    );
  }

  /// A conversation with nothing left on the server: every row sent before
  /// [before], the time the server answered at, kept and labelled as only on
  /// this device. What came after was given to this device since.
  void markOnlyHereBefore(MessageCacheSlot slot, DateTime before) {
    final conv = _conversationId(slot);
    if (conv == null) return;
    _db.execute(
      'UPDATE messages SET only_here = 1 '
      'WHERE conversation = ? AND created_at < ? AND only_here = 0',
      [conv, before.microsecondsSinceEpoch],
    );
  }

  /// As [markOnlyHereBefore], where devices follow retention: those rows go.
  void dropBefore(MessageCacheSlot slot, DateTime before) {
    final conv = _conversationId(slot);
    if (conv == null) return;
    _db.execute(
      'DELETE FROM messages WHERE conversation = ? AND created_at < ?',
      [conv, before.microsecondsSinceEpoch],
    );
  }

  /// Keeps every conversation to its newest [keep]; null keeps everything.
  void trimAll(int? keep) => _inTransaction(() => _trimEach(keep));

  /// Keeps the index at the person's level ([keep], null for everything).
  /// At a level other than the one it was last kept at, every conversation
  /// is trimmed to it and the background download's cursors are forgotten:
  /// a trim leaves a cursor below what is held, and a higher level has to
  /// be walked to from the top again. The level is noted here, not only in
  /// settings, so a change made while the index was shut applies when it
  /// opens.
  void applyLevel(int? keep) {
    final level = keep == null ? 'all' : '$keep';
    if (meta(_levelKey) == level) return;
    _inTransaction(() {
      _trimEach(keep);
      _db.execute("DELETE FROM meta WHERE substr(key, 1, 7) = 'cursor:'");
      setMeta(_levelKey, level);
    });
  }

  static const _levelKey = 'level';

  void _trimEach(int? keep) {
    if (keep == null) return;
    for (final row in _db.select('SELECT id FROM conversations')) {
      _trim(row['id'] as int, keep);
    }
  }

  void _trim(int conv, int keep) => _db.execute(
    'DELETE FROM messages WHERE conversation = ? AND message_id < '
    '(SELECT message_id FROM messages WHERE conversation = ? '
    'ORDER BY message_id DESC LIMIT 1 OFFSET ?)',
    [conv, conv, keep - 1],
  );

  // ── Reading ────────────────────────────────────────────────

  List<int> lockedIds(MessageCacheSlot slot) => _ids(slot, 'AND locked = 1');

  List<int> storedIds(MessageCacheSlot slot) => _ids(slot, '');

  /// The ids the server should still have: not marked only on this device.
  List<int> sharedIds(MessageCacheSlot slot) => _ids(slot, 'AND only_here = 0');

  /// How many messages [slot] holds, and its oldest and newest ids: where the
  /// background download carries on from.
  SearchBounds bounds(MessageCacheSlot slot) {
    final conv = _conversationId(slot);
    if (conv == null) return (count: 0, oldest: null, newest: null);
    final r = _db.select(
      'SELECT COUNT(*) AS n, MIN(message_id) AS lo, MAX(message_id) AS hi '
      'FROM messages WHERE conversation = ?',
      [conv],
    ).first;
    return (
      count: r['n'] as int,
      oldest: r['lo'] as int?,
      newest: r['hi'] as int?,
    );
  }

  String? textOf(MessageCacheSlot slot, int messageId) {
    final conv = _conversationId(slot);
    if (conv == null) return null;
    final rows = _db.select(
      'SELECT text FROM messages WHERE conversation = ? AND message_id = ?',
      [conv, messageId],
    );
    return rows.isEmpty ? null : rows.first['text'] as String;
  }

  List<int> _ids(MessageCacheSlot slot, String where) {
    final conv = _conversationId(slot);
    if (conv == null) return const [];
    return [
      for (final r in _db.select(
        'SELECT message_id FROM messages WHERE conversation = ? $where '
        'ORDER BY message_id',
        [conv],
      ))
        r['message_id'] as int,
    ];
  }

  /// Every conversation this index holds.
  List<MessageCacheSlot> conversations() => [
    for (final r in _db.select('SELECT scope, conv FROM conversations'))
      MessageCacheSlot.stored(r['scope'] as String, r['conv'] as String),
  ];

  /// Newest first, [limit] at a time; the next page passes the last hit's
  /// [SearchHit.rowId] as [beforeRowId].
  List<SearchHit> search(
    String input,
    SearchScope scope, {
    int limit = 50,
    int? beforeRowId,
  }) {
    final q = SearchQuery.compile(input);
    if (q.match == null && q.likes.isEmpty) return const [];
    final where = <String>['m.locked = 0'];
    final args = <Object?>[];
    switch (scope) {
      case ConversationScope(:final slot):
        where.add(
          'm.conversation = (SELECT id FROM conversations WHERE scope = ? AND conv = ?)',
        );
        args.addAll([slot.scope, slot.conversation]);
      case ScopesScope(:final scopes):
        if (scopes.isEmpty) return const [];
        where.add(
          'm.conversation IN (SELECT id FROM conversations WHERE scope IN '
          '(${List.filled(scopes.length, '?').join(',')}))',
        );
        args.addAll(scopes);
      case EverythingScope():
        break;
    }
    for (final like in q.likes) {
      where.add(r"m.text LIKE '%' || ? || '%' ESCAPE '\'");
      args.add(like);
    }
    if (beforeRowId != null) {
      where.add('m.id < ?');
      args.add(beforeRowId);
    }
    final String sql;
    final List<Object?> params;
    if (q.match != null) {
      sql =
          'SELECT m.*, c.scope, c.conv, '
          "highlight(messages_fts, 0, '${SearchHit.markStart}', "
          "'${SearchHit.markEnd}') AS snip "
          'FROM messages_fts f JOIN messages m ON m.id = f.rowid '
          'JOIN conversations c ON c.id = m.conversation '
          'WHERE messages_fts MATCH ? AND ${where.join(' AND ')} '
          'ORDER BY f.rowid DESC LIMIT ?';
      params = [q.match, ...args, limit];
    } else {
      sql =
          'SELECT m.*, c.scope, c.conv, NULL AS snip FROM messages m '
          'JOIN conversations c ON c.id = m.conversation '
          'WHERE ${where.join(' AND ')} ORDER BY m.id DESC LIMIT ?';
      params = [...args, limit];
    }
    final rows = _db.select(sql, params);
    final firstShort = q.likes.isEmpty ? null : _unescape(q.likes.first);
    return [
      for (final r in rows)
        SearchHit(
          slot: MessageCacheSlot.stored(
            r['scope'] as String,
            r['conv'] as String,
          ),
          messageId: r['message_id'] as int,
          senderId: r['sender_id'] as String?,
          senderName: r['sender_name'] as String,
          createdAt: DateTime.fromMicrosecondsSinceEpoch(
            r['created_at'] as int,
            isUtc: true,
          ),
          snippet: switch (r['snip']) {
            final String marked => _window(marked),
            _ => _likeSnippet(r['text'] as String, firstShort),
          },
          onlyHere: r['only_here'] == 1,
          unencrypted: r['unencrypted'] == 1,
          rowId: r['id'] as int,
        ),
    ];
  }

  static String _unescape(String like) => like
      .replaceAll(r'\%', '%')
      .replaceAll(r'\_', '_')
      .replaceAll(r'\\', r'\');

  /// For a search made only of short terms, which FTS5 cannot mark: the
  /// first match marked, then the same window.
  static String _likeSnippet(String text, String? term) {
    final at = term == null
        ? -1
        : text.toLowerCase().indexOf(term.toLowerCase());
    if (at < 0) return _window(text);
    final end = at + term!.length;
    return _window(
      '${text.substring(0, at)}${SearchHit.markStart}'
      '${text.substring(at, end)}${SearchHit.markEnd}${text.substring(end)}',
    );
  }

  /// A result's text, its matches marked: whole when it is short, else a
  /// window from a little before the first match. FTS5's own snippet counts
  /// trigrams, not words, so it cut a four-word message short.
  static String _window(String marked) {
    const before = 40;
    const width = 160;
    final s = SearchHit.markStart;
    final e = SearchHit.markEnd;
    if (marked.replaceAll(s, '').replaceAll(e, '').length <= width) {
      return marked;
    }
    final at = marked.indexOf(s);
    var start = at < 0 ? 0 : max(0, at - before);
    var end = min(marked.length, start + width);
    // Never end inside a mark, nor split a character in two.
    final cut = marked.substring(start, end);
    if (s.allMatches(cut).length > e.allMatches(cut).length) {
      end = marked.indexOf(e, end) + 1;
    }
    if (start > 0 && _lowSurrogate(marked.codeUnitAt(start))) start++;
    if (end < marked.length && _lowSurrogate(marked.codeUnitAt(end))) end--;
    return '${start > 0 ? '…' : ''}${marked.substring(start, end)}'
        '${end < marked.length ? '…' : ''}';
  }

  static bool _lowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

  SearchStats stats() => (
    bytes: sizeBytes(),
    messages:
        _db.select('SELECT count(*) FROM messages').first.columnAt(0) as int,
    conversations:
        _db.select('SELECT count(*) FROM conversations').first.columnAt(0)
            as int,
  );

  /// How many messages each scope holds: settings' count beside each
  /// server. A scope holding none is left out.
  Map<String, int> countsByScope() => {
    for (final r in _db.select(
      'SELECT c.scope, count(*) AS n FROM messages m '
      'JOIN conversations c ON m.conversation = c.id GROUP BY c.scope',
    ))
      r['scope'] as String: r['n'] as int,
  };

  int sizeBytes() {
    final count = _db.select('PRAGMA page_count').first.columnAt(0) as int;
    final size = _db.select('PRAGMA page_size').first.columnAt(0) as int;
    return count * size;
  }

  // ── Bookkeeping ────────────────────────────────────────────

  String? meta(String key) {
    final r = _db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  void setMeta(String key, String? value) {
    if (value == null) {
      _db.execute('DELETE FROM meta WHERE key = ?', [key]);
    } else {
      _db.execute(
        'INSERT INTO meta(key, value) VALUES (?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      );
    }
  }

  void close() => _db.close();

  int? _conversationId(MessageCacheSlot slot, {bool create = false}) {
    final r = _db.select(
      'SELECT id FROM conversations WHERE scope = ? AND conv = ?',
      [slot.scope, slot.conversation],
    );
    if (r.isNotEmpty) return r.first['id'] as int;
    if (!create) return null;
    _db.execute('INSERT INTO conversations(scope, conv) VALUES (?, ?)', [
      slot.scope,
      slot.conversation,
    ]);
    return _db.lastInsertRowId;
  }

  void _inTransaction(void Function() body) {
    _db.execute('BEGIN');
    try {
      body();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }
}
