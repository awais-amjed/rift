# Message search — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Search message text on the device, across channels, server DMs and central DMs. The device keeps an encrypted index whose depth the person chooses, and it follows every delete and edit.

**Architecture:**
- **The index:** one SQLite3MultipleCiphers database per profile, holding an FTS5 trigram index. It is owned by a background isolate, keyed from the seed, and fed by the code that already fetches rows.
- **Server support:** each server, and central, gains a deletes log (tombstones) and RPCs that report deletes, edits and each conversation's oldest surviving message since a time.
- **Background work:** a worker downloads older pages to the chosen depth. A catch-up applies the changes.

**Tech Stack:**
- Flutter/Dart, `sqlite3` 3.9.x (build hook `source: sqlite3mc`), `battery_plus`, `connectivity_plus` (already a dependency)
- Postgres/PostgREST (rift-self-host, rift-central)

**Spec:** `docs/message-search/DESIGN.md`. Read it first. The plan argues from it and does not repeat its reasons.

## Global Constraints

- Nothing decrypted reaches the disk unsealed. The index file is encrypted as a whole, and nothing else is written.
- **The key:** `HMAC-SHA256(masterSeed, "local-cache/search:v1")`. It is derived, never stored, and adds no keychain item.
- **No web support.** Every entry point is guarded with `if (kIsWeb)`, and the web shows no search UI.
- **Levels:** `50` (default), `1000`, `2000`, `everything`. A level is a **limit per conversation**.
- **A server whose RPC answers `PGRST202`** (older console) gets **no search at all**. Nothing of its is indexed. The UI copy is exactly: `This server needs an update for search.`
- **The only-on-this-device label** is exactly: `Only on this device`.
- **Tombstones are kept 90 days.** A device whose last catch-up for a server is older than that rechecks every stored id.
- **Tombstones are not written** for retention or history-cap removals, for a whole channel being deleted, or for account-deletion cascades.
- **Never log** a query, a snippet or a message's text.
- **Backend rules (`AGENTS.md`, *Backend*):**
  - A new numbered migration file; never edit an old one.
  - Add the file's line to `locked.sha256`.
  - New functions revoke from `PUBLIC, anon, authenticated` and grant by name.
  - Add `db_test.sh` cases.
- **App rules (`AGENTS.md`):**
  - `flutter analyze` is clean and `flutter test` passes before every commit.
  - Docs change in the commit that makes them wrong.
  - Commit locally, with the message through `git commit -F`, and stage specific paths.

## Review Focus

These are the input classes the spec implies and that are most likely to bite. Each has its test in the owning task.

1. **A query with FTS5 syntax in it** (`"`, `*`, `AND`, `NEAR(`, `-`, `:`) must be searched literally and must never raise. Covered by `SearchQuery` tests in Task 3.
2. **A query of 1–2 characters, or a mix such as `go to`,** must still find results through the `LIKE` path, for short terms combined with long ones. Task 3.
3. **Two messages with the same `created_at` down to the microsecond,** in different conversations, must both be stored, and the newest-first order must hold. Task 3.
4. **A delete arriving for a message the device never indexed,** or for a conversation it doesn't know, is a no-op and doesn't throw. The same goes for an edit of a locked row. Tasks 3 and 6.
5. **The seed changing, or a vault reset, while the backfill is mid-page** must not let a late write land in the new seed's index. Task 4's queue test.

---

## Phase 1 — Servers

### Task 1: The deletes log and changes RPCs on a server (rift-self-host)

**Files:**
- Create: `rift-self-host/migrations/089_message_changes.sql`
- Modify:
  - `rift-self-host/migrations/locked.sha256`
  - `rift-self-host/migrations/tests/policies_test.sql`
  - `rift-self-host/supabase/functions/update_server/index.ts`
  - `rift-self-host/supabase/functions/_shared/schema.ts`
  - `rift-self-host/API.md`

**Interfaces:**
- **Produces, schema:**
  - `message_tombstones(id BIGSERIAL PK, channel_id UUID NULL, dm_low UUID NULL, dm_high UUID NULL, message_id BIGINT NOT NULL, deleted_at TIMESTAMPTZ NOT NULL DEFAULT now())`
    - Exactly one of `channel_id` or the `dm_low`/`dm_high` pair is set.
    - Indexed on `(deleted_at)`.
    - No direct grants. It is read only through the RPCs.
  - `servers.devices_follow_retention BOOLEAN NOT NULL DEFAULT false`
  - `channels.devices_follow_retention BOOLEAN` (null means follow the server's setting)
- **Produces, RPCs** (all granted to `authenticated`):
  - `message_changes_since(p_since TIMESTAMPTZ) RETURNS JSONB` → `{now, stale, deleted: [{channel_id?, peer_id?, id}], oldest: [{channel_id?, peer_id?, id}]}`
    - `stale` is true when `p_since` is null or older than 90 days, and `deleted` is then empty.
    - `oldest` holds each readable conversation's `min(id)` that still exists.
    - Only channels the caller can read (the same test as `messages_select`) and DMs the caller is in.
  - `edited_messages_since(p_since TIMESTAMPTZ) RETURNS SETOF messages`. `SECURITY INVOKER`, so RLS applies. Rows with `edited_at > p_since`.
  - `edited_dm_messages_since(p_since TIMESTAMPTZ) RETURNS SETOF dm_messages`. Same rules.
  - `message_ids_present(p_channel UUID, p_peer UUID, p_from BIGINT, p_to BIGINT) RETURNS BIGINT[]`
    - Exactly one of `p_channel` or `p_peer` is given.
    - `p_to - p_from <= 5000`. A wider range is refused.
- **Produces, details:** `get_server_details()` includes `devices_follow_retention` beside `message_retention_days` and on each channel. `update_server` accepts it.

- [ ] **Step 1: Write the failing tests** in `policies_test.sql`, in the file's existing style (claims plus `SET LOCAL ROLE authenticated`, `ROLLBACK`):
  - A sender deleting their own message writes one tombstone.
  - A moderator's delete writes one.
  - A delete with `set_config('rift.retention','on',true)` writes none.
  - `DELETE FROM channels WHERE id = …` writes none for its messages.
  - Deleting a `users` row (the purge path) writes none.
  - A member who cannot read channel X gets nothing about X from `message_changes_since`.
  - `edited_messages_since` returns only readable rows.
  - `message_ids_present` with a range over 5000 raises.
  - `anon` cannot execute any of the four RPCs.
  - Server DMs: only the two parties see the tombstone.
- [ ] **Step 2: Run `./scripts/db_test.sh`.** Expected: the new cases fail, since the functions and table don't exist yet.
- [ ] **Step 3: Write `089_message_changes.sql`.**
  - The header says what it changes and why. Cite `DESIGN.md`'s *Keeping it true*.
  - An `AFTER DELETE ... FOR EACH ROW` trigger on `messages` and on `dm_messages` skips when any of these holds:
    - `current_setting('rift.retention', true) = 'on'`
    - the channel row no longer exists
    - the sender's `users` row (or for DMs either party's) no longer exists
  - An index on `messages (channel_id, edited_at) WHERE edited_at IS NOT NULL`, and the same on `dm_messages`.
  - A pg_cron job, `rift-tombstone-sweep`, deletes tombstones older than 90 days, daily.
  - The new columns.
  - `get_server_details` redefined with the new key. Copy the latest definition, from `058_server_details_overrides.sql`, and add to it.
  - Revokes and grants.
- [ ] **Step 4: `update_server`.** Accept `devices_follow_retention` (boolean) in `update_server/index.ts` and `_shared/schema.ts`, beside `message_retention_days`. Find where a channel's `retention_days` is written, and write the channel override the same way.
- [ ] **Step 5: Run the checks.** Add the line to `locked.sha256`, then run `./scripts/check_locked.sh && ./scripts/db_test.sh`. Expected: all pass.
- [ ] **Step 6: `API.md`.** Document the four RPCs, the new field, and the `PGRST202` meaning on older servers.
- [ ] **Step 7: Commit** in rift-self-host: "Log deleted messages so devices can follow them".

### Task 2: The same for central DMs (rift-central)

**Files:**
- Create: `rift-central/migrations/031_dm_changes.sql`
- Modify:
  - `rift-central/migrations/locked.sha256`
  - `rift-central/migrations/tests/policies_test.sql`

**Interfaces:**
- **Produces, table:** `dm_tombstones(id BIGSERIAL PK, dm_low UUID NOT NULL, dm_high UUID NOT NULL, message_id BIGINT NOT NULL, deleted_at TIMESTAMPTZ NOT NULL DEFAULT now())`
- **Produces, RPCs:**
  - `dm_changes_since(p_since TIMESTAMPTZ) RETURNS JSONB` → `{now, stale, deleted: [{peer_id, id}], oldest: [{peer_id, id}]}`. Limited to pairs containing `auth.uid()`.
  - `dm_edited_since(p_since TIMESTAMPTZ) RETURNS SETOF dm_messages`
  - `dm_ids_present(p_peer UUID, p_from BIGINT, p_to BIGINT) RETURNS BIGINT[]`

- [ ] **Step 1: Write the failing tests:**
  - A delete of your own message writes a tombstone.
  - The `send_dm` trim, which runs under `rift.quiet_deletes = 'on'`, writes none.
  - The retention job's function writes none.
  - Deleting a `users` row writes none.
  - A third person sees nothing.
  - `anon` cannot execute any of them.
- [ ] **Step 2: Run `./scripts/db_test.sh`.** Expected: the new cases fail.
- [ ] **Step 3: Write `031_dm_changes.sql`.**
  - The trigger skips when `current_setting('rift.quiet_deletes', true) = 'on'` or either party's `users` row is gone.
  - Move the 30-day retention delete (`006_jobs.sql`, the `rift-dm-retention` style job) into a function that sets `rift.quiet_deletes` first, and reschedule the cron job to call it.
  - Add the sweep job, the edited index, and the grants.
- [ ] **Step 4: Run the checks.** Add the line to `locked.sha256`, then run `./scripts/check_locked.sh && ./scripts/db_test.sh`. Expected: all pass.
- [ ] **Step 5: Commit** in rift-central: "Log deleted DMs so devices can follow them".

---

## Phase 2 — The index on the device

### Task 3: The encrypted store and the query compiler

**Files:**
- Modify:
  - `pubspec.yaml`: add `sqlite3: ^3.9.3`, and `hooks: user_defines: sqlite3: source: sqlite3mc`
  - `rift_crypto/lib/src/crypto_repository_identity.dart`: add `deriveSearchIndexKey`
  - `assets/licenses/`: SQLite3MultipleCiphers (MIT) and SQLite (public domain), the way other Dart-side native notices are kept
- Create:
  - `lib/data/classes/search_doc.dart`
  - `lib/data/classes/search_hit.dart`
  - `lib/logic/services/search/search_query.dart`
  - `lib/logic/services/search/search_store.dart`
- Test:
  - `test/search_store_test.dart`
  - `test/search_query_test.dart`
  - `test/search_doc_test.dart`

**Interfaces:**
- **Produces, in `rift_crypto`:** `Future<Uint8List> deriveSearchIndexKey(Uint8List masterSeed)`, which is `hmacSha256(key: masterSeed, message: 'local-cache/search:v1')`.
- **Produces, `SearchDoc`** (plain, `Equatable`):
  - Fields: `slot` (`MessageCacheSlot`), `int messageId`, `String? senderId`, `String senderName`, `DateTime createdAt`, `DateTime? editedAt`, `String text`, `bool unencrypted`, `bool locked`
  - `factory SearchDoc.fromMessage(ChatMessage m, MessageCacheSlot slot)`
    - `text` is the lines, in this order, of `m.text`, each attachment's file name, `m.preview?.title`, `m.preview?.url`, `m.poll?.question`, and each poll option, with empties skipped.
    - `locked = m.isLocked`, with `text` empty when it is locked.
    - `unencrypted = !m.isEncrypted`
  - `ChatMessage.id` is a string. Parse it to an int, and skip pending or local ids. This returns null then, so the factory is `static SearchDoc? fromMessage`.
- **Produces, `SearchHit`:**
  - Fields: `slot`, `int messageId`, `String? senderId`, `String senderName`, `DateTime createdAt`, `String snippet`, `bool onlyHere`, `bool unencrypted`, `int rowId`
- **Produces, `SearchQuery.compile(String input)`** → `({String? match, List<String> likes})`
  - Terms are split on whitespace.
  - Each term of 3 or more characters becomes `"term"` (inner `"` doubled), joined with ` AND `.
  - Each shorter term goes to `likes`, with `%` and `_` escaped.
  - An empty input gives `(match: null, likes: [])`.
- **Produces, `sealed class SearchScope`:** `SearchScope.conversation(MessageCacheSlot)`, `SearchScope.scopes(List<String> scopes)` (a server's two scopes), `SearchScope.everything()`
- **Produces, `SearchStore`** (synchronous; owned by one isolate in Task 5):
  - `static SearchStore open(String path, Uint8List key)`
    - Passes the key as raw hex (`PRAGMA key = "x'…'"`; check against sqlite3mc's docs for ChaCha20 and fall back to the hex string as a passphrase).
    - Then `journal_mode=WAL`, `synchronous=NORMAL`, and the schema below.
  - `static SearchStore memory(Uint8List key)`, for tests.
  - `void put(List<SearchDoc> docs, {required int? keep})`
    - Upserts on `(conversation, message_id)`. Then trims each touched conversation to its newest `keep` messages, where null means everything.
    - **Rowid scheme:** `createdAt.microsecondsSinceEpoch`. On a collision, probe `+1` until free. An existing message keeps its rowid.
  - `void remove(MessageCacheSlot slot, Iterable<int> ids)`
  - `void dropConversation(MessageCacheSlot slot)`
  - `void dropScope(String scope)`
  - `void markOnlyHere(MessageCacheSlot slot, int oldestSurviving)` sets the flag on rows with `message_id < oldestSurviving`.
  - `void dropBelow(MessageCacheSlot slot, int oldestSurviving)`
  - `void trimAll(int? keep)`
  - `List<int> lockedIds(MessageCacheSlot slot)`
  - `List<int> storedIds(MessageCacheSlot slot)`
  - `List<SearchHit> search(String input, SearchScope scope, {int limit = 50, int? beforeRowId})`
    - Uses `SearchQuery.compile`, with `ORDER BY rowid DESC LIMIT`.
    - The snippet comes from FTS5 `snippet()` when there is a match, and otherwise is the first 120 characters.
  - `int sizeBytes()`, which is `page_count * page_size`.
  - `String? meta(String key)` and `void setMeta(String key, String? value)`
  - `void close()`
- **Schema** (version 1 in `meta`):

```sql
CREATE TABLE conversations(id INTEGER PRIMARY KEY, scope TEXT NOT NULL, conv TEXT NOT NULL, UNIQUE(scope, conv));
CREATE TABLE messages(rowid INTEGER PRIMARY KEY, conversation INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  message_id INTEGER NOT NULL, sender_id TEXT, sender_name TEXT NOT NULL, created_at INTEGER NOT NULL, edited_at INTEGER,
  only_here INTEGER NOT NULL DEFAULT 0, unencrypted INTEGER NOT NULL DEFAULT 0, locked INTEGER NOT NULL DEFAULT 0,
  text TEXT NOT NULL, UNIQUE(conversation, message_id));
CREATE VIRTUAL TABLE messages_fts USING fts5(text, content='messages', content_rowid='rowid', tokenize='trigram');
-- the three standard external-content triggers (ai, ad, au) keep messages_fts in step
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
```

- [ ] **Step 1: Write the failing tests.**
  - **`search_query_test`:**
    - `compile('raspberry pi')` → `match: '"raspberry"'`, `likes: ['pi']`
    - `compile('say "hi" NEAR(x')` never contains an unescaped `"` or a bare operator
    - `compile('')` → `(null, [])`
  - **`search_doc_test`:**
    - The text order above.
    - A locked message gives empty text and `locked: true`.
    - A pending message (non-numeric id) gives null.
  - **`search_store_test`** (`SearchStore.memory`):
    - Put three docs, then `search('spberr')` finds "raspberry".
    - `search('ベリー')` finds `ラズベリーパイ`.
    - Case-insensitive.
    - Newest first when docs were put oldest-last.
    - Two docs with the same `createdAt` in different conversations are both found (Review Focus 3).
    - `put(keep: 2)` leaves the newest 2.
    - An edited doc is found by its new text and not its old text.
    - `remove` of an unknown id or unknown slot is a no-op (Review Focus 4).
    - `markOnlyHere` flags only older rows.
    - `dropBelow` removes only older rows.
    - `dropScope` removes both conversations of a server.
    - Scope `conversation` excludes others.
    - `search('go to')` returns rows containing "go" and "to" (Review Focus 2).
    - Queries containing `"`, `*`, `AND`, `NEAR(`, `-`, `:` do not throw (Review Focus 1).
    - A file opened with the wrong key throws on open.
- [ ] **Step 2: Run** `flutter test test/search_query_test.dart test/search_doc_test.dart test/search_store_test.dart`. Expected: they fail to compile, since nothing exists yet.
- [ ] **Step 3: Implement** the four files and `deriveSearchIndexKey`, and add the dependency and the license notices.
- [ ] **Step 4: Run the same tests, then `flutter analyze`.** Expected: all pass and analyze is clean. If `flutter test` can't load the sqlite3mc library on the test host, find out why before going on. The build hook should provide it under `flutter test`.
- [ ] **Step 5: Check a native build.** Run `flutter build linux --release`, then confirm `libsqlite3mc` is bundled (`find build/linux -name '*sqlite3mc*'`).
- [ ] **Step 6: Commit:** "Add the encrypted search store".

### Task 4: The index service, its isolate, and its wipes

**Files:**
- Create:
  - `lib/logic/services/search/search_index.dart`
  - `lib/logic/services/search/search_isolate.dart`
- Modify (each wipe site gains the matching `SearchIndex` call beside `MessageCache`):
  - `lib/logic/cubits/vault/vault_cubit.dart:211`
  - `lib/logic/cubits/server/server_crud.dart:254`
  - `lib/logic/cubits/central_dm/central_dm_cubit.dart:192`
  - `lib/logic/cubits/channel_chat/channel_chat_saved.dart` (pruning unlisted channels)
  - `lib/logic/cubits/dm/dm_quick_send.dart:84`
  - `lib/logic/services/forwarding/forward_service.dart:149`
- Test: `test/search_index_test.dart`

**Interfaces:**
- **Consumes:** `SearchStore`, `SearchDoc`, `SearchScope`, `SearchHit` from Task 3.
- **Produces, `SearchIndex`:** `static final SearchIndex instance`. Every method is async and runs in call order on one queue, the way `MessageCache` orders its work.
  - `Future<void> adopt(String seed)` opens, or reopens, the index for this seed. A different seed than the file's deletes the file first.
  - `Future<void> put(List<SearchDoc> docs)` uses the current level (Task 8's `SearchLevel`) as `keep`.
  - `remove`, `dropConversation`, `dropScope`, `markOnlyHere`, `dropBelow`, `trimAll`, `lockedIds`, `storedIds`, `search`, `sizeBytes`, `meta`, `setMeta`: the same signatures as `SearchStore`, returning `Future`s.
  - `Future<void> clear()` deletes the file and retires the seed. Writes queued after it are dropped, the same rule as `MessageCache`'s *Wiped means staying wiped*.
  - `Future<void> forgetScope(String scope)` drops it and shuts the scope to writes until `reopenScope(String scope)`.
  - The file is `<app support>/search.db`, profile-namespaced through `storage_namespace.dart`. On the web every method is a no-op.

- [ ] **Step 1: Write the failing tests** with a fake isolate runner (inject `SearchStore Function()` so the test runs in-process):
  - `clear()` followed by an already-queued `put` leaves nothing (Review Focus 5).
  - `forgetScope` then `put` to that scope is dropped until `reopenScope`.
  - Calls complete in order.
  - `adopt` with a new seed empties the index.
- [ ] **Step 2: Run** `flutter test test/search_index_test.dart`. Expected: it fails.
- [ ] **Step 3: Implement it.** One long-lived isolate owns the `SearchStore`, with messages over a `SendPort`. Add the wipe calls at each site listed.
- [ ] **Step 4: Run the tests and `flutter analyze`.** Expected: they pass.
- [ ] **Step 5: Commit:** "Run the search index on its own isolate and wipe it with the saved copies".

### Task 5: Feed the index from the chat cubits

**Files:**
- Create: `lib/logic/services/search/search_feed.dart`
- Modify: every `_saved.merge/update/remove` site found by
  `grep -rn "_saved\.\(merge\|update\|remove\)" lib`, which covers:
  - `channel_chat_history.dart`
  - `channel_chat_edit.dart`
  - `dm_history.dart`
  - `dm_edit.dart`
  - `central_dm_history.dart`
  - `central_dm_edit.dart`
  
  Also the live-arrival paths of the three cubits, and `saved_copy_refresh.dart`.
- Test: `test/search_feed_test.dart`

**Interfaces:**
- **Consumes:** `SearchIndex` (Task 4), `SearchDoc.fromMessage` (Task 3), `SearchSupport` (below).
- **Produces, `SearchFeed`:**
  - `SearchFeed({SearchIndex? index, SearchSupport? support})`
  - `void messages(MessageCacheSlot slot, List<ChatMessage> decrypted)` is called with the **decrypted** list, after the cubit's decrypt step. The raw rows that `_saved` takes are not enough.
  - `void removed(MessageCacheSlot slot, Iterable<String> messageIds)`
  - Both do nothing when `support.allows(slot.scope)` is false, or on the web.
- **Produces, `SearchSupport`:**
  - `bool allows(String scope)` reads a meta flag, `supported:<scope>`, which Task 6 sets.
  - A scope never checked is **not** allowed. Nothing is indexed until the server has answered once.

- [ ] **Step 1: Write the failing tests:**
  - `messages` with an unsupported scope writes nothing.
  - With a supported scope, it writes the docs.
  - Pending messages are skipped.
  - Dropped (forged) rows never reach it, because the cubit filters them first. Check this with a stub that records calls.
- [ ] **Step 2: Run the tests.** Expected: they fail.
- [ ] **Step 3: Implement `SearchFeed` and call it** beside each `_saved` call, and on each live arrival and edit.
- [ ] **Step 4: Run the tests, `flutter analyze` and the full `flutter test`.** Expected: all pass.
- [ ] **Step 5: Commit:** "Feed the search index from the chats".

### Task 6: Catch up on deletes, edits and retention

**Files:**
- Create:
  - `lib/data/apis/message_changes_api.dart` (bound to a `ServerSession`)
  - `lib/data/repositories/central_dm_repository_changes.dart`
  - `lib/data/classes/message_changes.dart`
  - `lib/logic/services/search/search_catch_up.dart`
- Modify:
  - `lib/data/classes/server_limits.dart`: `devicesFollowRetention`, JSON `devices_follow_retention`, default false
  - `lib/data/classes/channel.dart`: `bool? devicesFollowRetention`
- Test: `test/search_catch_up_test.dart`, `test/message_changes_test.dart`

**Interfaces:**
- **Consumes:** Task 1 and Task 2 RPCs, `SearchIndex`, and `SearchFeed`.
- **Produces, `decryptPage`:** `Future<List<ChatMessage>> decryptPage(MessageCacheSlot slot, List<Map<String, dynamic>> rows)`, one per kind (channel, server DM, central DM). It is extracted from the cubits' decrypt steps so it runs without an open cubit, and it applies the same open-or-lock-or-drop rules. Edited rows go through it, then `SearchFeed.messages`.
- **Produces, `MessageChanges`:**
  - `DateTime now`, `bool stale`, `List<({MessageCacheSlot slot, int id})> deleted`, `Map<MessageCacheSlot, int> oldest`
  - `factory MessageChanges.fromJson(Map, {required String supabaseUrl, required String serverId})`, plus `MessageChanges.fromCentralJson(Map)`
- **Produces, `MessageChangesApi`:**
  - `Future<MessageChanges?> since(DateTime? since)` returns null on `PGRST202`.
  - `Future<List<Map<String, dynamic>>> editedSince(DateTime since)` covers channels and DMs, in the flattened row shape `listMessages` produces.
  - `Future<Set<int>> idsPresent(MessageCacheSlot slot, int from, int to)`
- **Produces, `SearchCatchUp`:**
  - `Future<void> server(Server server)` and `Future<void> central()`
  - **Order:**
    1. Call `since(meta['since:<scope>'])`. On null, set `supported:<scope>` false, drop the scope, and stop.
    2. Set `supported:<scope>` true.
    3. Remove the tombstoned ids.
    4. Re-feed the edited rows.
    5. For each `oldest` entry: if `devicesFollowRetention` (the channel override, else the server's) is set, `dropBelow`; otherwise `markOnlyHere`.
    6. If `stale`, walk `storedIds` per conversation in ranges of 5000 through `idsPresent` and remove what is missing. Do not mark it only-here.
    7. Store `now` as `since:<scope>`.
  - Central DMs always mark, never drop.
  - **Runs:** at app start after the vault unlocks, on each server reconnect (`ServerReach`), and every 10 minutes while running. Never more than one run per scope at a time.

- [ ] **Step 1: Write the failing tests:**
  - `fromJson` parses both shapes.
  - Fake APIs: null from `since` leaves `supported` false and the scope empty.
  - Tombstones remove only their ids.
  - `stale` removes the ids `idsPresent` doesn't return, and marks nothing.
  - Follow-retention drops, while the default marks.
  - Central marks.
  - `since` is stored only after success, and a thrown error leaves the old `since`.
  - An unknown conversation in `deleted` is a no-op (Review Focus 4).
- [ ] **Step 2: Run the tests.** Expected: they fail.
- [ ] **Step 3: Implement the files and the `ServerLimits`/`Channel` fields.** Copy the shape `retentionDays` has, including the `copyWith` flags and `props`.
- [ ] **Step 4: Run the tests, `flutter analyze` and the full suite.** Expected: all pass.
- [ ] **Step 5: Commit:** "Keep the search index true to deletes, edits and retention".

### Task 7: The background download

**Files:**
- Modify: `pubspec.yaml` (`battery_plus`)
- Create:
  - `lib/logic/services/search/search_backfill.dart`
  - `lib/logic/services/search/backfill_holds.dart`
- Test: `test/backfill_holds_test.dart`, `test/search_backfill_test.dart`

**Interfaces:**
- **Consumes:** the existing page reads:
  - `ChannelMessagesApi` / `listMessages(beforeId:, limit:)`
  - the server DM page (`dm_messages_page`)
  - the central DM page
  - `decryptPage` (Task 6)
  
  It also uses `SearchIndex`, `SearchSupport`, and `SearchLevel` (Task 8).
- **Produces, `BackfillHolds.shouldHold`:** `static bool shouldHold({required bool inCall, required bool gameRunning, required bool isPhone, required bool unmetered, required int? batteryPercent, required bool charging})`
  - True when in a call or a game is running.
  - On a phone, also true when metered, or when the battery is under 20% and not charging.
- **Produces, `SearchBackfill`:** `start()` and `stop()`.
  - Walks supported scopes one server at a time, with one page in flight. Pages hold 100 rows. Waits 1500 ms between pages, and backs off 30 s → 10 min, doubling, on any refusal.
  - A conversation's cursor (`meta['cursor:<scope>|<conv>']`, the oldest id fetched, or `done`) resumes the walk.
  - It stops at the level's depth or at `done`.
  - It also re-reads `lockedIds` whose key has since arrived. It is called by the key-arrival path that already re-opens locked rows.
  - While `shouldHold` is true it waits, and it turns the game watcher (`GameWatchListener`) on while it has work.
  - The default level of 50 is one page per conversation.

- [ ] **Step 1: Write the failing tests:**
  - A `shouldHold` truth table covering each condition alone and combined.
  - With a fake API and a fake clock: it stops at depth.
  - It resumes from the cursor.
  - It backs off after a refusal.
  - It never has two pages in flight.
  - An unsupported scope is never fetched.
- [ ] **Step 2: Run the tests.** Expected: they fail.
- [ ] **Step 3: Implement it,** and start the worker after the vault unlocks, beside `SearchCatchUp`.
- [ ] **Step 4: Run the tests and `flutter analyze`.** Expected: they pass.
- [ ] **Step 5: Commit:** "Download older messages for search in the background".

---

## Phase 3 — What people see

### Task 8: The level setting

**Files:**
- Modify: `lib/logic/cubits/app/app_state.dart` and `app_cubit.dart`. Add a persisted `searchLevel` (`SearchLevel`, default `fifty`), then run `dart run build_runner build`.
- Create:
  - `lib/data/enums/search_level.dart`
  - `lib/presentation/screens/settings/widgets/search/`, a section in *General*
- Test: `test/search_level_test.dart`, plus the existing app state round-trip test

**Interfaces:**
- **Produces, `enum SearchLevel { fifty, thousand, twoThousand, everything }`:**
  - `int? get keep` (50, 1000, 2000, null)
  - `fromString` / `toJson`
- **The section shows:**
  - **The four choices** in an `AppDropdown`, each with an estimate: `average stored bytes per message × readable conversations × keep`. The average is measured from the index, or 700 bytes when it is empty. "Everything" shows "depends on history".
  - **The space used now** (`SearchIndex.sizeBytes`).
  - **A "Clear search history" button.** It confirms through `showCustomDialog`, then calls `SearchIndex.clear()` and re-adopts.
  - **A line per unsupported server:** `This server needs an update for search.`
- **On change:** `SearchIndex.trimAll(level.keep)`, and the backfill restarts.

- [ ] **Step 1: Write the failing tests:** the enum round-trip, `keep` values, the default `fifty` in `AppState`, and that a lower level calls `trimAll`.
- [ ] **Step 2: Run the tests.** Expected: they fail.
- [ ] **Step 3: Implement it.** Use short hints (`rift-short-ui-hints`) and `AppText` tokens only.
- [ ] **Step 4: Run the tests, `flutter analyze`, `test/clickable_cursor_test.dart` and `test/text_field_menu_test.dart`.** Expected: they pass.
- [ ] **Step 5: Commit:** "Let people choose how much history search keeps".

### Task 9: The owner's setting

**Files:**
- Modify:
  - `lib/presentation/screens/home/servers/server_settings/server_limits_controllers.dart`
  - `widgets/server_limits_section.dart`
  - `lib/presentation/screens/home/channels/settings/panels/channel_overview_panel.dart`
  - `lib/presentation/screens/home/dms/server_dm_settings_dialog.dart`
- Test: `test/server_limits_test.dart` (or the existing limits model test)

**Interfaces:**
- **Consumes:** `ServerLimits.devicesFollowRetention` and `Channel.devicesFollowRetention` from Task 6, and `update_server` from Task 1.
- **UI:** a two-choice row next to the retention period:
  - `Members' devices: Keep their copies` (default)
  - `Members' devices: Remove with the server`
  
  The channel panel adds a third choice, `Server default`. There is no wording about modified apps.

- [ ] **Step 1: Write the failing test:** `ServerLimits` JSON round-trips `devices_follow_retention`, and a missing key reads false (older servers).
- [ ] **Step 2: Run the test.** Expected: it fails, unless Task 6 already covered it. In that case, extend it.
- [ ] **Step 3: Implement the rows and the save path.**
- [ ] **Step 4: Run `flutter analyze` and the tests.** Expected: they pass.
- [ ] **Step 5: Commit:** "Let a server's owner choose whether devices keep removed messages".

### Task 10: Opening a conversation at a message

**Files:**
- Modify:
  - `lib/data/repositories/server_repository_chat_reads.dart`: a page around an id, made of two reads, `beforeId: id + 1` and `afterId: id`, joined
  - the server DM and central DM equivalents
  - the three chat cubits' open paths: `openChannel(…, atMessageId:)` and the same for DMs
  - `lib/presentation/common/chat/message_jump.dart` and `chat_message_list_jumps.dart`: jump after the page lands
- Create: `lib/presentation/common/chat/only_here_message_view.dart`
- Test: `test/message_around_page_test.dart`

**Interfaces:**
- **Produces:** `Future<APIResponse> listMessagesAround(..., required int messageId, int half = 25)` returns `{messages, has_more_before, has_more_after}`, newest first like `listMessages`.
- **Produces:** the cubits' `openAt(int messageId)` draws that page. Scrolling either way pages normally. It does not use the saved copy as a head start.
- **Produces:** `OnlyHereMessageView`, a read-only dialog showing one `SearchHit`:
  - the sender, the time (`formatClock`), and the full stored text
  - a Copy button and a `Only on this device` chip
  - no reactions, replies or pins

- [ ] **Step 1: Write the failing tests:**
  - The around-page join orders newest first, with no duplicate of the target.
  - `has_more_*` is computed from the spare rows (`Paging.split`).
- [ ] **Step 2: Run the tests.** Expected: they fail.
- [ ] **Step 3: Implement it.**
- [ ] **Step 4: Run the tests, `flutter analyze` and the full suite.** Expected: they pass.
- [ ] **Step 5: Commit:** "Open a conversation at a given message".

### Task 11: The search UI

**Files:**
- Create: `lib/logic/cubits/message_search/message_search_cubit.dart` and `_state.dart` (plain `Cubit`), and `lib/presentation/common/chat/search/` (one widget per file)
- Modify: the conversation header (magnifier) and a shortcut listener for Ctrl+F (Cmd+F on the Mac), modelled on `quick_switcher_shortcut.dart`
- Test: `test/message_search_cubit_test.dart`, `test/field_hit_area_test.dart` (add the search bar)

**Interfaces:**
- **Consumes:** `SearchIndex.search`, `SearchHit`, `SearchScope`, `openAt` (Task 10), `OnlyHereMessageView` (Task 10).
- **Produces, `MessageSearchState`:** `query`, `scope`, `List<SearchHit> hits`, `bool loading`, `bool hasMore`.
- **The cubit:** debounces input by 150 ms, pages with `beforeRowId` set to the last hit's `rowId`, and ignores stale answers (a query sequence number).
- **Opening a hit:** an `onlyHere` hit opens `OnlyHereMessageView`. Any other hit opens its conversation at that message.

- [ ] **Step 1: Mock and show the owner first.** Build two or three throwaway layouts of the search field and results: a panel from the header, a list replacing the chat, and a floating popover. Drive them on the Linux debug client, take screenshots, and get the owner's pick (`rift-pick-and-show`). Don't go on before the owner picks.
- [ ] **Step 2: Write the failing cubit tests:**
  - The debounce.
  - A stale answer is ignored.
  - Paging appends.
  - A scope change re-runs the search.
  - An empty query clears the hits.
- [ ] **Step 3: Run the tests.** Expected: they fail.
- [ ] **Step 4: Build the chosen layout.**
  - `TapToFocus` on the search bar, and `TextFieldContextMenu.builder`.
  - Hand cursors on result rows.
  - A result row shows the sender, the conversation, the time and the snippet with the match marked.
  - Chips for `Only on this device` and `Not encrypted` (`MessageOriginBadge`'s wording).
- [ ] **Step 5: Run the tests, `flutter analyze`, and the hit-area, cursor and text-menu tests.** Expected: they pass.
- [ ] **Step 6: Commit:** "Add message search".

### Task 12: Docs, the website and a live pass

**Files:**
- Modify:
  - `ARCHITECTURE.md`:
    - §1, the key ladder: the `local-cache/search:v1` rung
    - §4, *Saved on the device*: add the search index
    - the threat table row "Device thief": more history behind the same seed
    - the limits list: "devices follow retention" is honoured by official apps only
  - `rift-self-host/README.md`: the owner's setting, and that search needs this console version
  - `rift-website`: the home page's central DM line and the privacy policy, now saying "central deletes them after 30 days; the devices in the conversation may keep copies"
  - `TESTING.md`, with a row for search; `MANUAL_TESTING.md`, the log

- [ ] **Step 1: Update the docs** above.
- [ ] **Step 2: The live pass** on the laptop stack with the Linux test clients (after applying both migrations to the local stack):
  - Lana and Cara are in a channel. Cara goes offline (quit) while Lana deletes one message and edits another. Cara comes back: the deleted message is not found, and the edit is found by its new text only.
  - Set retention to 1 day on a channel with backdated rows (`db_test`-style backdating on the local DB). Cara's old messages show `Only on this device`. Switch the owner setting to remove: they are gone after the next catch-up.
  - Level "everything" on a channel with 20k seeded messages: watch `pg_stat_statements` and the server CPU for the backfill's load, and record the numbers.
  - An older-server case: a stack without the migration shows `This server needs an update for search.`
- [ ] **Step 3: Record the results** in `TESTING.md` and `MANUAL_TESTING.md`, saying what was checked and what was not.
- [ ] **Step 4: Commit** in each repository touched: "Document message search".
