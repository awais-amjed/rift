# Message search — design

Issue #18. Written Dec 11 2026, from a conversation with the owner. Not built yet.

## Why

People go looking for something said before: a link, an address, a decision,
a file someone posted. Rift's messages are end-to-end encrypted, so the server
cannot search them, and today the only thing a device keeps is the newest page
of each conversation it opened (`ARCHITECTURE.md` §4, *Saved on the device*).
Search has to run on the device, over text the device has decrypted.

## Goals

- Search the text of messages on the device: the body, attachment file names,
  and link titles. This covers channels, server DMs and central DMs.
- The person chooses how much history the device keeps, per conversation:
  the **newest 50** (the default), any number up to **100,000**, or
  **everything**.
- Choosing more downloads the older messages in the background. Only the
  searchable text is kept. Files, pictures and media are not downloaded.
- **Deletes and edits are always followed.** A message its sender or a
  moderator deleted stops being findable on every device. An edited message is
  found by its new text, not its old text.
- **Retention is a server's choice about its own disk.** By default a device
  keeps its copies of messages the server has since removed for retention or a
  history cap, and marks them **Only on this device**. A server owner can
  instead require members' devices to follow the server (see *The owner's
  setting*).
- Everything kept is encrypted on disk.

## Non-goals

- Searching on the server, in any form. A blind index (scrambled word tags
  the server matches) was considered and rejected. It leaks which messages
  share words, how common words are, and what people search for. It also only
  matches whole words.
- The web app. It saves no history today (`MessageCache` returns early on the
  web), and it gets no search in this work.
- Searching inside files, pictures or audio.
- Filters such as `from:` or `has:link`. They're worth doing later, and the
  schema should not rule them out.

## Anti-goals: it fails if

- Anything decrypted reaches the disk unsealed (`AGENTS.md`, *Crypto rules*).
- A deleted message can still be found on any device running an official
  app, however long that device was offline.
- The background download noticeably loads a small self-hosted server, such
  as one on a Raspberry Pi, or hurts a call or a game on the device.
- It adds a keychain item. On the Mac every keychain item means another
  password prompt after each update.
- A query or a message's text lands in the app's log (`ARCHITECTURE.md` §9).

## Approaches considered

| | How | Verdict |
|---|---|---|
| **A. Sealed files, searched in memory** | Each conversation's history in a sealed file like today's saved copy. The first search decrypts them all into memory and scans. | Rejected. Every edit or delete rewrites a whole sealed file, which can be megabytes for "everything". Memory grows with the history kept. |
| **B. Encrypted SQLite with FTS5** | One encrypted database per profile, with SQLite's full-text index. | **Chosen.** |
| **C. Tantivy and encrypted files, in Rust** (what Element's Seshat does) | A search engine library in the Rust crate. | Rejected. Much heavier, it duplicates what SQLite already does, and Rust doesn't run on the web either. |

**B in detail:** the Dart `sqlite3` package (3.9.x), with the build hook told
to bundle **SQLite3MultipleCiphers**:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc
```

The hook downloads ready-built libraries from the package's GitHub releases,
checked against SHA-256 hashes in the package, for Android, iOS, the Mac,
Windows and Linux. There's nothing to compile on our side. The package calls
the C library directly over FFI. It is not a Dart database and not sqflite's
platform-channel bridge.

**Verified Dec 11 on Linux x64** with the 3.9.3 release's `libsqlite3mc` (SQLite 3.54.1):

- FTS5 is compiled in (`ENABLE_FTS5`).
- The default cipher is ChaCha20-Poly1305.
- The file holds no plaintext, and it won't open without the key.
- The `trigram` tokenizer finds text inside words ("spberr" finds "raspberry"),
  finds Japanese inside a sentence with no custom tokenizer, and ignores case.

**Measured Dec 11** on an i7-12700H, through the Dart package, with messages of
about 145 characters each:

| | 200k messages | 1M messages |
|---|---|---|
| typical search, newest 50 | 4 ms | 21 ms |
| very common fragment, newest 50, ordered by a time column | 39 ms | 196 ms |
| the same, with rowid in time order (`ORDER BY rowid DESC`) | — | 0.17 ms |
| 1–2 letter query (no index; `LIKE` scan) | 38 ms | 192 ms |
| edit or delete one message | 0.4 ms | 0.5 ms |
| open the database | 22 ms | 33 ms |
| insert rate | 28k/s | 23k/s |
| file size | 145 MB | 713 MB |

- Dart matched SQLite's own command-line tool on the same queries. A word
  fragment took 9.6 ms against 9.0, and a 2-letter scan 88 ms against 87.
- Encryption makes searches about 2× slower and inserts about 1.5× slower.
- **The trigram index is about 4.5× the size of the text.** That size is the
  real cost.
- `detail=none` halves the file, but searching inside words then took 630 ms.
  Keep the default `detail=full`.

## The design

### The store

- **One encrypted database per profile** (`RIFT_PROFILE` namespacing, as
  `MessageCache`), in the app's support folder. It is not on the web.
- **Its key is a new rung of the seed's key ladder**
  (`CryptoRepository.deriveSearchIndexKey`, beside `deriveMessageCacheKey`). It
  is derived, never stored, so it adds no keychain item.
  - Pass it as a raw key if sqlite3mc accepts one. This skips sqlite3mc's own
    passphrase stretching, which is wasted work on a key that is already
    random.
  - When the seed changes, the database is deleted, as `MessageCache` does.
- **One background isolate owns the connection.** Every read and write goes
  through it, so the UI thread never waits on SQLite.
- **Rowid in time order.** "Newest matches first, stop at 50" must be
  `ORDER BY rowid DESC LIMIT n`, which FTS5 answers without reading every
  match.
  - The rowid is built from the message's `created_at`, with a tiebreak, so
    history downloaded later still sorts into place.
  - The server's own message id is a separate column, unique per conversation.
- **Only verified, decrypted text goes in.** Every row passes the existing
  open-or-lock-or-drop path first (`ARCHITECTURE.md` §4, *Three things a
  client can do with a row*):
  - A **dropped** row (bad signature) is never stored.
  - A **locked** row (no key yet) is recorded as locked, by id with no text.
    It is filled in when the key arrives.
- **What a stored message holds:**
  - the conversation
  - the server's message id
  - the sender's id and the display name to show
  - `created_at` and `edited_at`
  - an only-on-this-device flag
  - the searchable text: body, attachment file names, link titles and URLs,
    and a poll's question and options
  
  It keeps no ciphertext, signatures, reactions or reply quotes. It holds
  enough to draw a result row, not to rebuild the message.
- **Unencrypted messages** (webhooks, plain channels) are indexed the same
  way. A result shows the same badge the chat does.

### What gets indexed, and how much

The person picks the level in settings (a tab of its own,
`SETTINGS_TAB.md`), once for all conversations: **Newest n**, any number from
50 to 100,000 with 50, 500, 1,000 and 5,000 a tap away, or **Everything**.
Nothing applies until Save (or Enter in the box), since a change trims at
once and raising it downloads again. The level is a **limit**: each
conversation keeps at most that many of its newest messages, and whatever
falls past it is trimmed. That covers scrolling back further and newer
messages arriving. Under the choice is an
estimate of the space it will take, worked out from the conversations this
device can read, following the number as it is typed; then the space used
now, with a **Clear** button, and each server's state: needs an update, not
checked yet, or searchable with the messages kept from it.

- **Newest 50 (default):** the newest page of every conversation this device
  can read, whether or not it was ever opened. Search then finds recent
  things anywhere. It is one page per conversation the first time, and after
  that only what is new.
- **More:** older pages are downloaded in the background back to the chosen
  depth, or to the start for "everything".
- **Lowering the level** trims the oldest rows down to the new depth.
- **Any change of level** also forgets where the background download had got
  to in each conversation, so a higher level walks down from the newest again
  (re-reading the newest page once) rather than from below a trim. The index
  notes the level it was kept at, so a change made while it was shut applies
  when it opens.
- **The estimate** is what a message takes in the index now (its file size
  over the messages it holds, or 700 bytes before it holds any) × the
  conversations it holds × the level. "Everything" says it depends on how long each history is.
- **Everything the device sees anyway goes in as it arrives:** live messages,
  pages opened, and `SavedCopyRefresh`'s reads, up to the limit. Like the
  saved copy, the index is fed by the code that fetches rows. Unlike the saved
  copy, rows are merged in. That is only safe because the deletes log below
  tells the device about everything removed while it was away.

### The background download

- Pages come through the same reads the chat uses (`channel_messages`,
  `dm_messages_page`, central's DM page), going backwards, newest first.
- **Pages of 500.** A server since self-host 091 answers up to 500 (it was
  100). One from before answers 101 whatever is asked, so a page of exactly
  101 is read as one that may have more after it. Measured Dec 12 2026
  through PostgREST, on a 20,000-message channel: 2.7–3.4 ms a page of 100,
  7.5–12.4 ms a page of 500. The server's work for the whole walk barely
  changes; the walk itself is a fifth of the pauses.
- **Paced so a small server barely notices it:**
  - one server at a time
  - one page in flight
  - a pause between pages (1.5 s)
  - a full stop on any refusal or rate limit, retried later with backoff
- **It holds off while it would get in the way**, each as the person
  chooses in Settings → Search (`BackfillChoices`):
  - while a game is running, on a computer, on by default
    (`RunningGameCubit`; it watches only during a call or with the activity
    status on, so the download turns the watcher on while it has work, and
    only with this on)
  - on a phone on mobile data, on by default
  - during a call, **off by default** (owner's call, Dec 12 2026): Rift is
    mostly open during calls, and someone who only opens it then would
    otherwise come to search and find no history
  - on a phone with the battery low, always
  
  It runs only while the app is running. There's no OS background job, and
  no notification: Settings → Search shows where it is
  (`SETTINGS_TAB.md`, *Download progress*).
- **It resumes where it stopped.** Each conversation keeps a cursor (the
  oldest id fetched) in the database.
- **When the conversation list changes:**
  - Gaining access to a conversation starts its download.
  - Losing access drops its rows. That covers a channel the server stops
    listing, leaving a server, being kicked or banned, and signing out of
    central. These are the moments `MessageCache` is wiped, so the same hooks
    are used.

### Keeping it true: deletes and edits

**While the app is open,** the open conversation already hears edits and
deletes, and those update the index.

**For everything else, the servers keep a short log.** Today a delete removes
the row and leaves no trace, so a device that was offline has no way to learn
of it.

- **A new migration in `rift-self-host`:**
  - **A `message_tombstones` table:** conversation, message id, `deleted_at`.
  - **Filled by an `AFTER DELETE` trigger on `messages` and `dm_messages`.**
    - It skips deletes made by retention or the history cap. `app.enforce_retention`
      sets a transaction-local flag the trigger checks.
    - It skips the cascade when a whole channel is deleted. That reaches
      devices as the channel leaving the list.
    - It skips cascades from an account being deleted. That is cleanup, not
      the sender taking back what they said, and in central it would also
      wipe the other person's own messages. The account-deletion paths set a
      transaction-local flag, the way retention does. On a self-hosted server
      a member's row is only deleted by the server purge, which already sets
      `rift.retention`, since `leave_server` only marks them banned. Devices
      keep these messages as **Only on this device**. A person being harassed
      keeps the record.
  - **One RPC, `message_changes_since(p_since)`,** answers for every
    conversation on that server that the caller can read today. RLS matches
    `messages_select` and the DM policies. It returns:
    - the tombstones since `p_since`
    - the ids and rows edited since `p_since` (`edited_at`), which needs an
      index on it
    - each conversation's oldest surviving message id (see *Retention* below)
    - the server time to use as the next `p_since`
  - **Tombstones are swept after a window** (the builder picks it; 90 days is
    a reasonable start). A device whose last catch-up is older than the
    window can't trust the log. It rechecks every stored id against the
    server instead, with an RPC that returns which of a range of ids still
    exist, in compact form. What is already marked "Only on this device" is
    not rechecked: retention had taken it, and nobody can delete it after
    that.
  - Grants, revokes and `db_test.sh` cases follow the backend rules in
    `AGENTS.md`. `locked.sha256` gets the new line.
- **The same in `rift-central`** for central DMs (`dm_messages`, its `send_dm`
  trim, its nightly retention and account deletion): tombstones are skipped
  for all three, and the changes RPC is limited to the two people in the
  conversation. A tombstone stores both people's ids, so the RPC can still
  check the pair after one account is gone.
- **When the app catches up:** at start, on reconnect, when a server on the
  list signs in (a new device lists the account's servers before each has),
  and every so often while running. It is one call per server and one to central, never one per
  conversation.

**Older servers** (consoles from before the migration) have no
`message_changes_since`, so a device cannot learn what was deleted there
while it was away. **Those servers get no search at all** until they update:
nothing of theirs is indexed, settings lists them first as "Needs an update",
and the search field says "This server needs an update for search." Updating is one button in the console.
Keeping even the newest page would let a deleted message be found until
someone reopened that conversation.

### Retention and "Only on this device"

- **Removal by retention or the history cap writes no tombstone.** A device
  keeps those rows.
- **How a row becomes "Only on this device":** a row whose message id is
  older than its conversation's oldest surviving id (from
  `message_changes_since`) is flagged.
- **Opening such a result** shows the message on its own, read-only: no
  reactions, replies, pins or jump into the live chat, since nobody else can
  see it anymore. It can be read and its text copied.
- **Two devices can disagree.** A laptop finds a two-month-old message and a
  new phone can't, because the server no longer has it to download. The label
  explains this.

### The owner's setting

- **A new server setting** sits next to retention in Manage server, and in the
  console's settings for a server that has them. Its default is the first
  option:
  - "Members' devices: **keep their copies**"
  - "Members' devices: **remove with the server**"
- **Stored on the server** (a `servers` column and a `channels` override, as
  `retention_days` and `history_cap` are), and returned with the server's
  details.
- **When set to remove:** on catch-up, devices drop rows older than the
  conversation's oldest surviving id instead of flagging them.
- Server DMs follow the server's setting.
- **Central DMs keep their copies** past central's 30 days, decided Dec 11.
  Being able to keep a record helps someone who is being harassed. The website's home
  page ("kept 30 days") and the privacy policy ("deleted automatically after
  30 days") are reworded to say that central deletes them after 30 days, but
  the devices in the conversation may keep copies.
- **It is honoured by Rift's own apps only.** A modified app can ignore it,
  just as it can ignore a delete. Say this in `ARCHITECTURE.md` alongside the
  other limits. Don't say it in the app or the console.

### Searching

- **A search field** opens from a magnifier in the conversation header and
  from Ctrl+F (Cmd+F on the Mac). It searches the open conversation by
  default, and one tap widens it to this server or to everything.
- **From the quick switcher** (Ctrl+K, or the magnifier over a phone's list),
  the last row searches the messages for what was typed, over the server on
  screen (Home: the Rift DMs) and then everything. Nothing is open there, so
  on a desktop the panel opens where the switcher was. Added Dec 12 2026:
  before it, a phone had to open a channel to search at all.
- **Results:** newest first, each with the sender, the conversation (left
  out inside one conversation, where every result is in it), the time
  (`formatClock`), and a snippet with the match marked. Messages are flagged
  **Only on this device** or **Not encrypted** where it applies.
- **A query of three or more characters** uses the index. A shorter one falls
  back to a `LIKE` scan, which is fine at these sizes.
- **Opening a result** opens its conversation at that message. This is new
  work:
  - Today `MessageJumper` only scrolls to a message that is already loaded,
    and nothing fetches history around a given id.
  - The open needs a page centred on the message (`before` and `after` around
    its id), drawn with the usual open-or-lock-or-drop path.
  - Scrolling up or down from there loads more as usual.
- **Mocked and shown first.** The search UI's exact look is mocked as
  options and shown to the owner before it's built (pick-and-show).

### Privacy and the threat model

- **What a device thief can find** without the password is unchanged: the
  index is sealed under the seed, like the saved copy and the clips. There is
  just more history behind that same lock. Update `ARCHITECTURE.md`'s threat
  table row, and §4 *Saved on the device*.
- **While Rift runs,** the open database and recent results are in memory.
  That's the same exposure as the conversations open on screen.
- **The file name** says it is the search index and says nothing about which
  servers or people it covers. Inside, the database is encrypted, including
  its schema.
- **Logs** never hold a query, a snippet or a message's text. Counts and
  timings are fine.

## Docs to change

The doc changes in the commit that makes it wrong:

- `ARCHITECTURE.md`:
  - §4 *Saved on the device*
  - the threat table
  - the key ladder in §1
  - the honoured-by-official-apps limit
- `API.md` in `rift-self-host`: the changes RPC and the id-check RPC.
- `rift-self-host/README.md` and the website docs: the owner's setting, and
  that search needs a newer console.
- `rift-website`: the home page's central DM line and the privacy policy (see
  *The owner's setting*).
- The license notices: SQLite3MultipleCiphers (MIT) and SQLite (public
  domain).
- `TESTING.md` rows as things are driven live.

## Testing

- **Pure tests:**
  - insert, edit, delete, trim and level change on an in-memory encrypted
    database
  - newest-first ordering when history arrives out of order
  - the Only-on-this-device flagging
  - the owner's remove setting
  - tombstone handling
  - a locked row filled in later
- **`db_test.sh` in both backends:**
  - the trigger records sender and moderator deletes, and skips retention
    and channel deletion
  - RLS on tombstones and on the changes RPC: a member without read access
    sees nothing
  - the grants
- **Live:** two clients, one offline while the other deletes and edits; the
  first comes back and neither the old text nor the deleted message is
  found. Also a download of "everything" on a large channel against the
  laptop stack, watching the server's load.

## Left to the builder

- The tombstone window, the pacing numbers, and how often the app catches up.
- The exact rowid scheme, as long as `rowid DESC` is newest first.
- The schema's details, and whether the id-recheck RPC returns ranges or a
  bitmap.
- Whether bot panels' and embeds' text is indexed. Leaning yes, if it's text a
  person reads. Note that a webhook or panel update does not set `edited_at`,
  so indexing panels means the changes RPC has to see those updates some
  other way.
