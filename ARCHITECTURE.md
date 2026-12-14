# Rift Architecture

How the pieces fit and why they were chosen that way. **An overview, not a
reference** — this used to be the document the project was built from, and grew
into a deep dive on everything at once. The detail has better homes now:

| For | Read |
|---|---|
| The exact formats a second implementation must match | `WIRE.md`, frozen by `test/wire_vectors.json` |
| What a server stores, and who may read it | the migrations in `rift-self-host` and `rift-central`, split by kind — tables, helpers, RPCs, triggers, realtime, storage, jobs, security |
| What a client may call, and over which transport | `API.md` in `rift-self-host` |
| What a bot may see, hear and say | `BOTS.md` |
| How calls and shares work underneath, and the measurements behind them | `CALLS.md` |

What stays here is the shape of the system and the decisions behind it — the part
you cannot reconstruct from the code, because it is largely about what was *not*
built.

## Components

| Component | Role | Repository |
|---|---|---|
| Flutter app | UI on all platforms; all cryptography runs client-side (`CryptoRepository`) | `rift` |
| Rust core (`rust/`) | Screen capture + audio pipeline, publishes to LiveKit via flutter_rust_bridge | `rift` |
| Self-hosted server | One Supabase project (Postgres + Edge Functions) + one or more LiveKit servers. Anyone can run one; holds users, channels, messages, and E2E keyring material | `rift-self-host` |
| Central Supabase | Optional convenience service run by the project: account (email+password) + encrypted vault backups. Never required — privacy mode works without it | `rift-central` |
| Bot SDKs | TypeScript and Rust. Each a second implementation of the wire format, not a binding | `rift-bot-sdk-node`, `rift-bot-sdk-rust` |
| Directory moderation | A separate site with its own accounts for reviewing reports against central's public directory. Never part of the app | `rift-admin` |
| On-device models | The image classifier each device runs on pictures it has decrypted, to decide whether to show them plainly — the server never sees a picture, so this is the only place one can be judged. A chat video is judged by its poster before it is drawn and by a picture every second (two on a phone) while it plays (`ClipSafety`) | `rift-models` |

The schema and the endpoints for both servers are in their own repositories, so a
migration named here is a file there. They are the source of truth; this document
is the reasoning behind them.

Patched dependencies are kept until upstream releases each fix. LiveKit's Rust
SDKs come from a public fork, `awais-amjed/livekit-rust-sdks`, whose `rift`
branch is a LiveKit release with our changes on top (`RIFT.md` there says what
and why) and is pinned by commit in `rust/Cargo.toml`. The rest are copies in
`third_party/`, each with a `RIFT_PATCHES.md` that lists its changes and says
when it can go back.

Where the two schemas hold the same idea they use the same names — `users`,
`dm_messages`, `read_state`. Central's account row was `dm_profiles` until it was
written down as migrations: it is the account, and it holds more than a directory
profile.

The trust model in one line: **self-hosted server admins are trusted with membership and (plaintext
metadata of) their own server; the central server and hosting providers are trusted with nothing** —
everything they store is encrypted client-side.

---

## 1. Identity & vault — [Implemented]

Every user's identity derives from a single **256-bit master seed**, generated
on-device at vault creation. Nothing about identity is created server-side, so
there is no account to take away and no escrowed key to compel.

```
password ──Argon2id(salt, 64 MiB, 2 iter)──► vault key (256-bit)
                                                │
master seed (random 32 B) ◄──AES-256-GCM decrypt┘        (EncryptedSeed blob)
   │
   ├─ HMAC-SHA256(seed, "<host>:<server_id>:<version>") ──► Ed25519 keypair (SIWS login + signing)
   ├─ HMAC-SHA256(seed, "<host>:<server_id>:identity")  ──► stable_id (permanent per-server identity)
   ├─ HMAC-SHA256(seed, "<host>:chat:<version>")        ──► X25519 keypair (sealing: DMs, channel keys)
   ├─ HMAC-SHA256(seed, "vault:v1")                     ──► vault blob key (AES-256-GCM)
   ├─ HMAC-SHA256(seed, "local-cache/messages:v1")      ──► saved-conversations key (this device only)
   ├─ HMAC-SHA256(seed, "local-cache/clips:v1")         ──► kept call clips key (this device only)
   └─ HMAC-SHA256(seed, "local-cache/search:v1")        ──► message search index key (this device only)
```

These properties are load-bearing:

- **Identities are per server.** `<host>` is the hostname and `<server_id>` the
  server, so two servers cannot correlate a member by key material — and two
  servers sharing one Supabase project still get distinct `auth.uid()`s.
- **The chat keypair is per *host*, not per server, and pinned at `v1`.**
  Everything ever sealed to somebody is opened with it, so rotating it would make
  all of that unreadable. The signing key above carries a version; this one
  deliberately does not.
- **`stable_id` outlives keys**, so rotating a keypair cannot launder a ban.
- **A server's address is therefore permanent.** Everything above is keyed on
  the host, so moving a server to a new address makes every member a stranger
  and their history unreadable. A DNS name is the indirection that makes this a
  non-issue: repoint the record and the host never changed. `rift-self-host`
  states it as a rule.
- **A client stores that address once and never asks again.** `supabaseUrl` is
  captured when the invite is resolved, and every HTTP address — the API,
  attachments, avatars — is built from it. The one address a client takes
  *from* the server are its LiveKit nodes (`livekit_nodes`, §5), which is why
  voice is the only thing a server can move without moving its members.
- **A server's id is its own word, and the list holds one row per id.** The
  client finds a server by its id alone — its token, its socket, its removal —
  so a join whose `register` names another id than the invite resolved to is
  refused, and so is one whose id is already listed at another address (one
  server joined by two addresses, or a server answering with another's id,
  which anyone holding an invite to it can read). A merge or restore keeps
  the first row of an id (`ServerCubit.listedElsewhere`,
  `ServerImportMerge.deduplicate`).
- **Argon2id runs off the UI thread**, and the seed lives in platform secure
  storage — never in HydratedBloc state. On Windows that is a DPAPI-sealed file
  in the profile's folder under Local AppData (`ProfileSecureStorage`), not the
  plugin's own file in Roaming AppData, which a domain copies to every PC the
  person signs in to. Every write leaves a copy beside it, sealed the same
  (`secure_storage.dat.good`), which goes back in place if the file's bytes
  are ever damaged and goes with it when the vault is wiped. File and copy
  alike that neither open are DPAPI refusing them (an admin's password reset,
  a domain key out of reach), not damage: they stay in place and the vault
  says it cannot read its keys, below. On the Mac it is the login keychain; the Mac's dev build
  (Rift Dev) keeps its own in a plain file in its folder instead, since without
  an Apple Team ID the keychain asks for the password after every rebuild, and
  a release build never keeps them unsealed
  (`StorageNamespace.secretsPlaceFor`).
- **Storage that cannot be read is not "no vault".** A locked keyring, or a
  keystore error, is `AuthStatus.unreadable`: a screen that says so and tries
  again, never onboarding, which would make a new identity over the one there.
  On Android the plugin is told not to wipe itself on a read error
  (`resetOnError: false`), which was its default. Creating or restoring a vault
  writes every stored value as one record (`SecureStorageRepository.replaceVault`,
  a journal a start finishes), so a kill midway cannot leave one vault's seed
  beside another's wraps (review, Nov 22 2026).

`rift_crypto` implements all of it, with no Flutter in it, and is the
**reference implementation**: the wire vectors are generated from it, and the
TypeScript and Rust bot SDKs are held to those vectors without reading a line of it.

A **backup file** is portable JSON carrying client-side-encrypted blobs: the
seed under the password, the seed under the recovery key, the server list, and
those two wraps again, sealed under the seed's vault key with when they last
changed and which account's password wraps the seed (`BackupFile.wraps`).
Losing both the password and the recovery key loses all of it, and that is the
trade being made rather than a gap.

**The newer wraps win, wherever they meet.** Each device uploads the wraps it
holds, so a phone that never heard of a recovery key replaced on the desktop put
the old one back with its next backup: the new key stopped working and the retired
one worked again. Now a device that meets a backup of its own vault with newer
wraps adopts them (`VaultCubit.syncWraps`), and one holding newer wraps than the
cloud pushes them. Only wraps sealed under the seed count, so a central cannot
hand a device a pair of its choosing. Backups from before this carry no clock and
are older than any device's own. Found in review and fixed Nov 22 2026, not yet
seen across two real devices.

---

## 2. Self-hosted server auth — [Implemented]

Members authenticate with a **signature, never a password**: the client signs a
Sign-In-With-Solana message using the Ed25519 key derived above, GoTrue's web3
grant verifies it, and what comes back is an ordinary Supabase session.
Everything after is standard — PostgREST under row-level security, with edge
functions only where a secret or a pre-membership step is genuinely involved.

The SIWS message names `localhost` as its domain and URI on **every** server.
That is a constant, not a placeholder: GoTrue refuses most real addresses, and
those two fields exist so a *wallet* can say which site is asking. Rift has no
wallet, and the key is derived per `(host, server_id)` and posted only to the
host it was derived for. `WIRE.md` §4 freezes the template.

There is no key rotation. It was removed deliberately: a rotating identity is a
ban that launders itself, and the recovery story is the seed.

---

## 3. Central account & cloud backup — [Implemented]

Optional, and genuinely so — privacy mode contacts nothing but the servers you
join. What an account buys is a backup of the vault, and a way to be found.

**One password, split two ways.** It stretches into two independent values: one
becomes the credential GoTrue stores, the other never leaves the device and is
what encrypts the vault blob. Central holds a password verifier and a ciphertext
it cannot open, and neither half yields the other. A vault made in privacy mode
keeps its own password until the device signs in; from then on its seed is
wrapped by the account password like any other, so a new device restores with
nothing else typed. The vault keeps the account's email beside the wrap
(`VaultCubit.seedWrapEmail`), since it is the salt of that derivation and the
session that knew it can end; a file restored by hand asks for it beside the
password. And a device signing in to a backup of its own vault — the same seed —
combines the two rather than asking which identity to keep.

A device whose vault is *another* identity's waits for the answer. Until the
person picks one, Rift DMs publish nothing and read nothing: the account's
directory row keeps the keys of the vault its backup holds, and the device says
"Choose which vault to keep" (`CentralDmStatus.otherVault`). Signing in used to
write this device's keys over them at once, before the question was answered, and
friends sealed to a vault that restoring the backup then threw away (found in
review, Nov 21 2026). Keeping this device's vault replaces the backup, and the keys
go up after it; restoring the backup replaces the seed in place, and Rift DMs set
themselves up again under it.

**Another identity's backup is overwritten only by that answer.** Every other
upload looks first and stops at one, asking again instead
(`SupabaseBackupCubit._uploadBackup`). The question used to live only in memory,
so a server joined before it was answered, a restart, or the vault made after a
reset uploaded over the other identity. The seed is not put under the account's
password until the answer either. "Sign out of this device" wipes the vault only
once a fresh download proves the backup is this vault, or the person says to
anyway; Reset vault signs out of the account first (review, Nov 22 2026).

A **recovery key**, shown once at vault creation, is the second door. Central
cannot reset a password into a readable vault — resetting the credential half
leaves the ciphertext exactly as unreadable as before. That is the honest
behaviour, and the support burden is the price. The one exception is a device
still signed in: its seed is already unwrapped, so a forgotten password is
replaced there with the emailed reauthentication code alone, which GoTrue
checks before it takes the new verifier (it skips the check for a session
signed in under 24 hours ago). The seed is re-wrapped from memory and a new
recovery key is shown, since whoever forgot the password has probably lost
the key too.

**Deleting the account** (Settings → Account & backup) is central's
`delete_account`. It asks for the password again and signs in with it, because the
function refuses a session that did not begin with a password in the last ten
minutes: a phone left unlocked is not enough to destroy an account. It also
refuses for a day after the password changes (`password_changes`), because a
session under a day old may set a password with no emailed code; the owner is
emailed about the change and has that day to take the account back. Every central
row cascades from the Auth user but one: `dm_tombstones` keeps the account's id
beside the other person's for up to 90 days, so that person's devices still learn
what it took back before it went (§4, *Searching messages*). The other person's
devices may also keep their own copies of the text, which no deletion reaches. The
function empties the person's Storage folders (the backup, DM files, bug-report
logs, directory icons), then deletes the user, which takes the rest with it. Auth keeps no record of sign-ins in the database for it to leave behind
(`GOTRUE_AUDIT_LOG_DISABLE_POSTGRES`, with `central-audit-log-prune` nightly in
case), and a backup whose account went some other way is removed by the nightly
sweep (`orphaned_backups`). The servers on the device are untouched, since they never belonged to the
account, and the device re-wraps its seed under the typed password, the one a
vault with no account opens with. The person's DM partners lose those
conversations too, because each one is a single shared record. An account
banned from publishing in the directory leaves a hash of its address and the
servers it listed, so deleting it does not lift the ban (`directory_ban_marks`,
described in `rift-central`'s `docs/DIRECTORY.md`).

Central also runs the **public server directory** (opt-in, each listing proved by
a token the server's admin mints, so the listing follows the server's admins: one
publishing over another's takes it over, from central 021) and the **push relay**, which exists because an
FCM token is scoped to the app's Firebase project, so a self-hosted server cannot
wake its own members' phones. Relaying teaches central a device token and a
moment: not the sender, not the text, not the server or the channel. The push
says one thing, to Google as well: whether central rang it for one of its own
DMs (`central`) or forwarded it for a server (`wake`), so a phone whose central
session has expired can still say that a Rift DM arrived. A token stays
with the account that registered it (`device_tokens_own`), so signing out deletes
this device's first; left behind, it went on ringing the phone for the account that
had left, and the next account signed in there was never rung.

---

## 4. Chat encryption — [Implemented]

Two designs, because two shapes of conversation have different key problems.

**Design 1 — encrypt to identity (DMs).** The conversation key falls out of an
X25519 exchange between the two chat identities, so there is nothing to
distribute and nothing for a server to hold. Both ends derive the same bytes from
opposite halves.

**Design 2 — wrapped channel key (channels).** One symmetric key per channel,
sealed individually to each member and stored as a keyring row. Adding a member
is a wrap; removing one is a rotation. Scrollback stays readable because old
versions are never discarded, and a member who joins after a rotation can open
the old versions too, so they read what was said before it. Two things are kept
back: what a channel said while it was private (everything up to
`rotate_from_key_version`), and anything before a bot's grant.

### The key chain [Implemented October 2026]

Sealing every version to every member does not last. A channel of 50,000 that
rotates once a day (a ban a day) grows by 50,000 keyring rows a day, and a
newcomer a year in is owed 365 of them. So a rotation also stores a **link**: the
outgoing key sealed under the incoming one, the way Keybase chains a team's key
generations.

```
linkKey = HMAC-SHA256(newerKey, "keylink:v1")
link    = AES-256-GCM(olderKey, linkKey, nonce,
                      aad: "keylink:v1:<channelId>:<newerVersion>")
```

Whoever holds version n opens n − 1 from it, and so on down. A link only reaches
backwards, so it gives a banned member nothing: they are never sealed the version
that would open it. Two rotations are never linked, because what came before them
is not the next person's to read: the one that ends a channel's **private
stretch**, and the one a **bot's grant** starts at (bots are forward-only). The
sweep says which rotations may be linked, and `store_channel_key_link` refuses the
rest again on the server, because a server holding such a link could hand it over.
It also takes a link only for the version just minted, since a revoked grant
leaves no record of where it began.

What a member is sealed is then the current version and the top of each linked
stretch, not every version. And a member's client, having opened a link and found
it agrees with a row it already holds, drops that row (`prune_channel_keys`), so a
member keeps about one row per stretch. A link is the minter's word, which the
server cannot check: a member who mints a bad one costs a newcomer the history
below it, never a member a key they hold, because a sealed row always wins over a
link and a row is only dropped once its link is checked against it
(`ChannelKeyChain`).

The work itself — who lacks what — is found in the database, 500 entries to a
batch, and a channel's work goes to one online member at a time
(`channel_key_work`, `API.md` in `rift-self-host`). A rotation in a channel of
50,000 is still 50,000 seals, about a minute for one member's desktop client;
the chain is what keeps that from piling up.

**A removal changes the key at most once an hour.** A ban, a kick, somebody
taken out of a private channel or a bot's grant revoked waits until the current
key is an hour old, so a busy server's bans share one change instead of paying
50,000 seals each. The server stops serving the person the moment they are
removed; what the change adds is that a server operator passing them ciphertext
anyway gets nothing past it, and that now holds within the hour rather than at
once. Somebody taken out of a private voice channel, or leaving it, is also
taken out of a call running there at once (the `change_channel_members`
function). Additions are not held back — a bot's grant, a private channel opening —
since waiting only keeps somebody out longer. A job each minute
(`app.ring_due_rotations`) rings the server when a held-back change falls due,
so an online member makes it on time.

### Channels that are not encrypted [Implemented October 2026]

A public channel anybody can join protects little by being encrypted: the people
it hides messages from, the server's operator included, can join and read. And
encryption is what makes a big channel expensive (*The key chain*, above). So a
channel manager can turn it off for a public text channel
(`set_channel_encrypted`, in the channel's Access settings). Private channels and
voice stay encrypted; closing a channel turns it back on.

While it is off, members post their messages in the clear (`key_version = 0`) in
the same body they would have sealed, polls included, files uploaded as they are, and still
signed, so the server cannot put words under anybody's name. The key never
changes there, so bans cost nothing; members are still sealed the key, so what was
encrypted before the switch stays readable to whoever joins, and turning it back
on rotates past anybody removed meanwhile. A message that is only text goes as
bare text, so an older client shows the words rather than the body's JSON.

The danger is a server switching it off quietly, so every switch posts who did it
in the channel, and every client draws the channel as "Not encrypted" — an amber
chip in the header, a notice over the composer — from the flag the server sends.
Those stand in for the per-message badge, which would otherwise be on every row,
and for the NOT ENCRYPTED pill a file sent unencrypted carries elsewhere.
The client also holds the line the database does: a private or voice channel is
encrypted whatever the server says (`Channel.isEncrypted`), since whoever runs the
database can skip its own rule, and the system message with it.
Bots see what they saw before: plaintext rows addressed to them, nothing else.

One bot row reaches past its channel. A bot's player that names its voice call
(`WIRE.md` §5) is readable, and pressable, by whoever can see that call, even
from a private text channel they cannot read: the music is the call's, and
everyone hearing it must be able to skip or stop it. It is the bot's own
plaintext panel and nothing else — not the command that started it, not the
channel's name or its other rows (`BOTS.md`, *A panel that stays in sight*).

### DM topology — two tiers

Same Design-1 crypto in both; different hosts, different policies. Central is a
**funnel, not a home** — the project runs on no revenue, so central hosting cost
has to stay flat. People meet there and move real conversations to a server they
share.

On screen the central tier is "Rift DMs", under the rail's Home, and a
server's tier is that server's **Inbox**, a button above its channels: one name
each, so the two are never confused. Its column searches your own friends
(central's `search_friends`, never anybody else's account) and the chats
already loaded, and your account sits at the top of its Friends page.

|               | Central DMs                            | Server DMs                                     |
|---------------|----------------------------------------|------------------------------------------------|
| Purpose       | discovery + first contact              | real conversations                             |
| Storage       | central Supabase                       | a self-hosted server both users are members of |
| Identity keys | X25519 derived for the central host    | X25519 derived for that server's host          |
| Delivery      | GoTrue RLS + native Realtime           | Edge Functions + Realtime Broadcast            |
| Limits        | per-sender daily quota; 30-day TTL; per-conversation history cap (oldest trimmed first) — fixed, Rift's call | no message quota, but a cap on *new* conversations an hour (10 by default); a TTL and a history cap the admin sets, **off by default** |
| Media         | allowed; counts against quota, per-file size cap | allowed; per-file size cap the admin sets, and blobs swept with their messages |
| Unread badges | `read_state` cursors + `unread_counts()` | the same, for channels and DMs alike |

Central's limits are enforced server-side, so a modified client cannot bypass
them. Privacy-mode users simply have no central DMs; server DMs still work.

### Signatures

Every message is Ed25519-signed by its sender over a canonical payload
(`WIRE.md` §3). Without it a shared channel key would let any member — or the
server — forge a message from anybody in the room.

### Safety codes [Implemented September 2026]

A published key is only somebody's key if the server handing it over is
honest, so a pair can check for themselves: `SafetyCode` (in `rift_crypto`)
hashes both chat public keys with both user ids — 5200 rounds of SHA-256, the
two halves sorted by their own digits — into sixty digits both devices
compute identically, read off each person's profile and compared aloud or
side by side. Digits only: nothing scans a QR, so drawing one was decoration
on the screen that exists to be read.

Marking somebody verified stores **the code that was seen**, per device, in
`AppState.verifiedCodes` and nowhere else. A key that changes afterwards no
longer matches what was stored, and the profile says so rather than going on
claiming they are verified — which is the half that catches an interception
that starts later.

Most people never compare codes, so a change is also caught without one.
Each device remembers the chat key it last saw for everybody it has a DM
with or a profile open on (`AppState.seenKeys`, a `SeenKey` per person):
trust on first sight, so the first key says nothing and any later one is a
change. A change draws a line in the DM at the moment it was noticed and
turns the header's "Encrypted" chip into an amber "Key changed", which stays
— on a phone too — until the safety code has been opened. For somebody you
had verified it stays until the new code is marked as matching or the
verification forgotten — and until then nothing is sent to them: the DM's
composer gives way to a notice offering the code (`KeyCheckGate`), and the
forward list leaves them out — noting first the keys the conversation lists
give for verified people, so a change is caught there even in a conversation
not opened since. Verifying said this key was theirs, so a new
one is not sealed to until somebody looks; "Forget" is the way to send
anyway. Everybody else is only told. The record is public keys and is never
uploaded; another device of yours keeps its own.

A server DM hears a new key while it is open. The `users` row moving rings
`members` on the server topic, and `DmCubit` reads its conversation list again,
which carries each peer's key; a changed one is derived anew and the open page read
again under it, so what was sealed to the old key shows as locked at once. A Rift
DM notices at its next list read — an arriving message or a launch — because
central rings nothing when a profile's key changes. Either way a derived DM key is
only reused while the peer key it came from is still the one listed.

A listed key is whatever its owner wrote: every member sets their own
`chat_public_key`, and neither server nor central checks it is a key. So the client
reads one through `CryptoRepository.chatPublicKeyOrNull`, and one that is not 32
bytes of base64 counts as none — that person's messages are locked and nobody
else's are touched. Thrown instead, a single member's bad value emptied the DM
list of everyone who talked to them and stopped a channel's key being sealed to
anybody new (found in review, Nov 21 2026).

It covers the key a message is *sealed to*, not yet the key it is signed
with: a member row carries `chat_public_key` and no signing key, so adding
that means a column and a migration first.

### Three things a client can do with a row [Implemented August 2026]

Reading a message has three outcomes, and for a long time two of them shared a line.

| Outcome | When | What the reader sees |
|---|---|---|
| **Opened** | decrypted and verified, or never sealed (a webhook, `key_version 0`) | the message |
| **Locked** | sealed under a key version this device does not hold, or signed correctly but not opening under the key it does hold | a placeholder row: author, time, and a lock |
| **Dropped** | the signature does not verify, or the sender's key is gone so it cannot be checked | nothing, ever, and no hint that anything was there |

The middle row used to be the last one. A member nobody had wrapped for yet had every message
dropped by the same `continue` that drops a forgery, so a busy channel came back empty — and the
UI, seeing no key, covered it with a full-screen *Waiting for channel access* that hid whatever
**could** be read. Once webhooks arrived that included messages needing no key at all.

**A missing key is not a failure.** It is the ordinary state of a new member for as long as it
takes another client to come online and wrap for them, and the message is real, its author is
real, and it opens by itself when the key lands. A bad signature is somebody forging a message,
and it must leave no trace at all — a placeholder there would let a forger prove a message
existed. Same line of code, opposite requirements.

So a channel with no key now renders what it has: locked rows in place, webhook messages readable
among them, and the composer replaced by a banner — sending needs the same key, so there is no
half-open state to offer. The full-screen wait survives for the one case where it is still the
honest answer: nothing came back at all, so there is no list to show and nothing to say but why.

The same holds when the key this device has is the wrong one: a DM key derived from a peer key
that has since changed, a channel key wrapped wrong. The signature is checked first and covers the
ciphertext, so a row that verifies and then fails to open is genuine and simply unreadable here —
locked, not dropped (`openSealed`). Dropping those was what emptied a DM the moment the other
person's key changed. Channels, server DMs and Rift DMs all take this path, and a DM with no key
at all shows its rows locked too.

The rule lives in one place per kind, `ChannelRows` and `DmRows`, which the chats and message
search all call — its catch-up (`SearchCatchUp`, opening edited rows with no conversation open) and
its background download (`SearchBackfill`) — so search never holds a row the chat would not have
shown.

The locked row carries the author and the timestamp, which are columns the server already keeps in
the clear (§4, *metadata is visible*). Showing them reveals nothing a member without the key could
not read off the table directly, and without them the row says nothing about whose history this is.

**Signatures are checked in Rust, and a pass is remembered for the run.** Opening a channel
checks each row twice, once in the saved copy and again in the server's page, and checks every row
again on each later open. Ed25519 in pure Dart costs a few milliseconds a row even in a release
build, so a page held the main thread for a fifth of a second on a phone, and in a debug build long
enough for Android to report the app not responding. On a desktop or phone the check now runs in the
Rust library on a worker thread (`NativeSignatureVerifier`, ed25519-dalek's strict check, which
also refuses a key or `R` of small order, as the browser does); the web keeps the Dart path, which
runs on Web Crypto there. A pass is also kept in memory, never on disk, under a SHA-256 of the
sender's key, the signature and the signed bytes together (`_verifyEd25519`), which saves the trip
to Rust. The same signature under another key, channel or version is a different entry and is
checked in full. A failure is never remembered. Measured Nov 12 on a phone, profile build: the
first open of a channel spent about 210 ms of the main thread on signature checks in Dart, 84 ms
once passes were remembered, and 1–3 ms with Rust; a reopen spends none.

### Attachments

Encrypted under their own key, carried inside the sealed message body, so the
bucket holds opaque bytes. A stored file is named for the conversation it was
sent in (a channel's id, or `dm_<a>_<b>`), and a member may fetch it only where
they can read that conversation (`chat_attachments_select`); a server from
before that let any of its members fetch any file. On central a DM's file sits
in its sender's folder, and only the sender and the people they have sent a DM
to may fetch it (`dm_attachment_readable`); before Nov 18 2026 every account
could, though only as ciphertext. An account holds at most 1 GB and 5,000 DM files
at a time, and the nightly sweep takes each after 31 days (`account_storage_ceiling`);
past that Storage refuses the upload with `account_storage_full`, which the app
puts into words. Deleting a message has to delete its blobs, and
storage refuses a direct delete — so that path goes through an endpoint holding
the Storage API rather than any database role. Since console 1.9.0 a message
names its files beside the sealed body (`attachment_paths`: each attachment, a
video's poster, a link card's picture), and the server checks each is its
sender's own upload under that conversation's folder. Deleting the message, by
anyone, puts them in the server's trash, and `sweep_attachments` removes those
no other message names (the console runs it every five minutes from 1.9.1; on
an older server each app asks for it); that is how a moderator's or a report's delete frees
them. A file is deleted directly only by its uploader (`chat_attachments_delete`).
The sender's app also removes its own message's files at once
(`AttachmentCleanup.forMessage`), which covers a message from before 1.9.0 or on
an older server, where nothing names them and the sweep collects only what is
older than the oldest message left; it never deletes from another's body, whose
paths are that sender's word (found in the Nov 22 review). An app sending to an
older server leaves the column out on PostgREST's `PGRST204` and sends again
(`ServerDb.withFilesNamed`). A send that is refused removes what it uploaded, and
a retry names the files its first attempt put up rather than uploading them
again (`UploadedFiles`). Refused means the database said no: the gateway's own
502, 503 or 504 is no answer, and the send is held like one over a dead socket
(`ServerDb.run`), since an insert left waiting can still land after the gateway
gives up (seen live Nov 22, when a refusal there deleted a stored message's
picture).

The sealing runs in the Rust library (`NativeBlobCipher`) on a desktop or
phone, off the UI thread: the Dart reference froze the window for seconds on a
big file. The web keeps the Dart path, on WebCrypto. Both write the same bytes
and check themselves against the same GCM specification vector.

**A big file can go up unencrypted, if its sender chooses** [Implemented
October 2026]. In a self-hosted server's public channel, a file of 25 MB or
more can be sent as it is, and the composer says the server can see it before
it goes. The file's name and the message stay sealed, and the sealed body
carries a SHA-256 of the bytes, so the server can read the file but not swap
it. It is badged NOT ENCRYPTED wherever it is drawn, with no setting, and a
forward re-encrypts it. A client from before this fails to open the file and
still shows the message (`WIRE.md` §8). Never in a DM or a private channel: on a server from
before `chat_attachments_select` asked about the conversation, every member
could fetch every stored file, so a plain file there would have been open to
the whole server (found in the Oct 7 security review).

How big a file can be at all is the operator's: the console sets storage's
limit and records it, and no server's own cap goes past it (`max_file_bytes`).

**A big file never has to fit in memory** [Implemented October 2026]. Past
16 MB (`AttachmentStaging.inMemoryMaxBytes`) a file is only pointed at when it
is staged, and is read, sealed and sent a chunk at a time:

- *Sealed under STREAM*: 1 MiB chunks, each its own AES-GCM message under a
  nonce holding the chunk's position and whether it is the last, so the server
  cannot reorder, drop or cut off chunks without a tag failing. Nothing about
  the layout is written into the blob, so a client from before this fails the
  file's tag and shows the rest of the message (`WIRE.md` §8, and its vectors).
- *Uploaded over tus* (Storage's resumable upload), about 16 MB to a request,
  because a browser will not stream a request body; a failed request resumes
  from the offset the server reports.
- *Downloaded as one response*, each chunk opened as it completes, rather than
  in ranged spans, which Storage's file backend can be slow to start: left at
  its default `STORAGE_FILE_ETAG_ALGORITHM`, md5, it hashes the whole file
  before answering any request, ranged or not (about 1.7 s for 650 MB,
  measured Oct 7). `rift-self-host`'s compose file sets it to `mtime` (Nov 11
  2026: a one-byte range of a 300 MB file in 5 ms rather than 460 ms), but a
  server on an older compose file still pays it. A
  dropped connection resumes with a range from the
first chunk not yet opened. It is saved beside the chosen name and renamed into
  place only once everything has opened, so a tampered or truncated file
  leaves nothing behind. Each platform saves through its own dialog
  (`file_save/save_target.dart`), and a copy the app makes of a picked or
  dropped file is the app's to delete (`PendingAttachment.temporary`).
- *Played as it downloads* [November 2026]: a chat video is read where its
  player wants it (`ChunkedBlobReader`). A run fetches from some chunk on,
  opened as it lands, and pauses a little ahead of what has been played; only a
  read far from every run (an MP4's index at its end, a seek) starts another,
  up to three side by side. A run asks for a bounded range at a time (8 to 32
  chunks): an open-ended request left unread still fills the system's socket
  buffers, tens of megabytes on a fast link, so only a bounded one stops a
  paused video downloading on (measured Nov 11: a paused 55 MB video had been
  sent whole). A run's first range is a quarter of that, each after it twice
  the last, and it keeps ahead of the player only as far as it has been read
  in order: opening a video, a demuxer looks at the middle of the file once,
  and a full range there cost two (replayed from a recorded player's reads,
  Nov 11: 3 s of play then pause asked for 33 chunks before, 9 after). The last couple of dozen chunks stay in memory, never the whole
  file. A file sealed in one
  piece, or sent unencrypted (whose digest checks only at the end), is fetched
  whole to play, up to 64 MB (`ChatClip.wholeMaxBytes`).
- *Read whole only within a limit* [Nov 22 2026]: a picture is fetched the
  moment it comes into view and a sound when it is played, so a picture past
  16 MB or a sound past 64 MB is drawn as a file to save
  (`MessageAttachments.drawnAs`), and nothing read whole goes past 65 MB
  whatever its message says (`AttachmentRepository.wholeMaxBytes`). A request
  is given 30 s and a second for each 100 KB (`StorageRest.timeoutFor`), and
  torn down when that runs out rather than left to finish unheard.

### Saved on the device [Implemented September 2026]

Each conversation this device opens — a channel, a server DM, a central DM —
keeps its newest page (`ChatMessageOps.pageSize`) in a file, so the next open
draws it before asking the server anything, and a conversation can still be read
with no connection. Before this, the only thing kept locally was the outbox,
for as long as the app was open.

**A head start, never the answer.** Every open still fetches the newest page and
replaces the drawn copy outright, never merges into it. A saved copy cannot know
what was deleted, edited or reacted to since, and merging would keep a message a
moderator removed. The cost is that a deleted message can show for the moment
the fetch takes. While the copy is on screen nothing on it can be acted on, and
the composer takes typing but holds the send until the fetch lands. A fetch
that takes longer than a quarter of a second puts a "Loading new messages" pill
over the top of the list (`FetchingLatestOverlay`): the copy looks just like
the conversation as it stands, and on a distant server people read it as the
latest for the second it took. When the
fetch fails, the copy stays up and a notice above the composer says what it is.
The composer is kept, still holding the send, so whatever was typed survives the
retry.

**What it costs the server: nothing to open, one read to leave.** Drawing a
copy asks the server nothing, and the open that follows makes the same requests
it always did. The one addition is for your own messages: a send answers with an
id, not a row, so leaving a conversation you sent in reads its newest page once
more, and that page is what gets saved. A conversation is left when another opens
over it, when it is closed or covered, and when the app quits, which hides the
window and gives the save up to three seconds (`BeforeQuit`). Measured Sep 28
with `pg_stat_statements` over the same scripted session: 83 statements before,
85 after, all of it that one read.

**Brought up to date when something rings.** The copy was saved when the
conversation was last left, so on its own it lacks the very message a
notification, a chime or an in-app banner is about, and that message arrived a
ping after the click. So a message that rings for a conversation with a copy
reads what is newer than the copy's newest row, and merges it in
(`SavedCopyRefresh`): one read per burst, usually one row, and nothing for a muted
conversation or one never opened on this device. More than a page newer, and the
newest page replaces the copy, so it never holds a gap. This is still a head
start: the open that follows replaces it with a fresh page as ever.

**Rows, not messages.** What is saved is the rows exactly as the server sent
them, so a saved row goes back through the same open-or-lock-or-drop path as a
fresh one (*Three things a client can do with a row*, above). A channel's keys
come from the server, so its copy carries the key versions it was sealed under.
It also carries the display names its `@mentions` resolved to, which come from a
member lookup that fails offline. A DM's key is worked out on the device and is
not stored.

**Sealed as a whole**, AES-256-GCM under a key from its own rung of the ladder
(§1), with file and folder names that are HMACs under the same key. The rows are
mostly ciphertext already, but not all of it: webhook messages, author names,
times and reactions are in the clear on a row. The file is exactly as readable
as the seed that can already open the conversations, and no more.

**Wiped with whatever could open it.** Leaving a server removes its channels and
DMs; signing out of central removes central's; a vault reset removes everything;
a channel the server stops listing is pruned. File operations run in the order
asked, and a wipe refuses writes asked for after it, because leaving a server is
exactly what makes the chat cubits save the conversation that is closing. Not on
the web, whose storage is the browser's. Android backs up nothing of Rift's and
moves nothing to a new phone (`res/xml/data_extraction_rules.xml`): the seed's
Keystore key cannot go with it, and without the key the restored copy of secure
storage could not be read at all. On the desktops it stays out of the
Documents folder, which Windows often syncs to OneDrive
(`StorageNamespace.profileDirectory`). iOS backs it up, sealed but not yet
excluded. See `MessageCache` and `SavedConversation`.

**Call clips, the same way** [November 2026]. The newest ten clips of calls
(`CALLS.md`, *Clipping a call*) are kept so a closed trim view can be opened
again. They are the decrypted sound of encrypted calls, so each is sealed under
a key of its own derived from the seed (`deriveClipKey`), in the profile's
`clips` folder, and goes with the vault reset (`ClipLibrary`).

**Search, the same way** [December 2026]. The text of messages kept for
search, often far more history than the saved copies hold, is in one database
sealed under a key of its own from the seed, wiped with the rest (*Searching
messages*, below).

**Pictures too, in the clear** [October 2026]. Avatars and server and directory
icons are kept on disk between runs, so a restart draws them without downloading
each one again (`MediaDiskCache`, behind `MediaStore.images`). They are not
sealed: each is a picture every member of its server can already see. Together
they do say whom this device has seen, so a vault reset deletes them. Leaving a server does not; its pictures
go when nothing has drawn them for a month, or sooner when the folder passes its
size. A file is named by the SHA-256 of the host and the path, never the path
alone, since a server chooses its own paths and could repeat another's to leave
its bytes in that one's place; the copy in memory is held the same way. A
decrypted attachment in memory, and the picture check's verdict on it, are held
under its server and what opens it — path, key and nonce
(`Attachment.contentKey`, `MediaStore.attachmentKey`) — never its id or its
path alone, both of which its sender chooses: a second message reusing an id
was drawn with the first one's "safe" verdict (Nov 22 review). Attachments never go to disk: they are decrypted
message content. The one copy outside memory is a chat sound playing on Linux,
where the system player takes only a file: it is written under
`$XDG_RUNTIME_DIR` (memory-backed, the user's alone) and deleted when the card
lets go (`ChatAudioSource`). On the Mac that player would write it to the
temporary folder, so a chat sound plays through the chat video player instead,
from memory (`ChatSoundPlayer`; driven on a Mac Dec 1, 4 and 5 2026, `TESTING.md`). A chat video never leaves memory: the system's own player
(GStreamer on Linux, the Media Engine on Windows, AVFoundation on the Mac, with whatever
decoders the system has: Rift ships none) asks Rust for it a block at a time, Rust asks the
app, which fetches it as it plays (above, *Played as it downloads*), and Rust
draws its pictures into a runner texture, as a
watched share's are (on Windows on the runner's own GPU device, where it decodes video)
(`ChatClip`, `rust/src/clips`). AVFoundation reads it through a resource loader that
answers from those blocks (`rust/src/clips/macos`), told the file's type from its first
bytes, having no name to go by; its pictures stay on the GPU as IOSurface pixel buffers
(driven on a Mac Dec 1 2026). It asks only as far ahead as it plays: a 600 MB video
was fetched at about twice its playing rate, and not at all while paused (Dec 5 2026). On Android ExoPlayer plays it with the phone's own
decoders into a Flutter texture, asking the app for each 512 KB block over a channel and
keeping the last few (`ChatClips.kt`, `AndroidChatClip`). While a playing video waits for the file — most often a seek past what has been fetched — the card shows the loading dots: ExoPlayer says so as it starts waiting (`ChatClip.waiting`), and elsewhere the card takes a clock that stands still for half a second as the sign. On a phone a playing video pauses when Rift goes out of sight (Home, another app, the screen off), as other chat apps' do; on a desktop or the web it plays on. Starting one never pauses other apps' sound. On the web the browser's own `<video>` plays it from a
URL the page itself answers, through Rift's service worker (`web/clip-sw.js`,
`WebClipStream`): the worker answers each range the player asks for by asking the page
that made the request, which reads it from the same reader, so a big video plays as it
downloads there too. The bytes go page to worker in memory, under `no-store`, and a page
answers only for its own videos (a random token per play); another tab, or a page
without the token, gets a 404. Where there is no worker in control (Firefox's private
windows, a page not on a secure origin, the first moment of a first visit), the video is
read whole into a `blob:` URL, as before. The worker is why Flutter's own loader is told
of no service worker (`web/flutter_bootstrap.js`): its default replaced any worker it
found with Flutter's, which unregisters itself and reloads the page. Its card's poster, the first picture, is
made by the **sender**, from the file on their device, by the same player
(`ChatClip.posterToSend`; on the web from the picked file's `blob:` URL, on Android by
`MediaMetadataRetriever` from the picked file), and sealed beside
the video as a small JPEG attachment of its own (`Attachment.poster`, `WIRE.md` §8), as a link
preview's picture is. So a reader's card fetches that picture and not a byte of the video
until play is pressed; before Nov 11 each reader read the video's index and first picture
for one, about 3 MB of a 58 MB file. A video sent before posters, or from a device whose
build cannot play video (iOS for now), has none and stays dark until played, and a
forward carries the poster it came with. In the app's cache folder, which the OS may empty and Android
and iOS leave out of backups; not on the web.

### Searching messages [Implemented December 2026]

The server holds ciphertext, so search runs on the device, over text the device
has already opened. Not on the web, which keeps no history. The design and its
measurements are in `docs/message-search/DESIGN.md`.

**One encrypted database per profile** (`search.db`, beside the saved
conversations): SQLite built as SQLite3MultipleCiphers, so the whole file,
schema included, is ChaCha20-Poly1305 under a raw key from its own rung of the
ladder (§1). The key is derived, never stored, so it adds no keychain item, and
a new seed deletes the file. Its full-text index is FTS5's trigram tokenizer,
which finds text inside words and in languages without spaces; a query under
three characters is a plain scan instead. One isolate owns the connection
(`SearchIndex`, `SearchStore`), and a row's id is built from its time, so
"newest first" is the index's own order however late history arrives.

**What goes in is what the chat would show.** Rows reach the index only through
`ChannelRows` and `DmRows` (*Three things a client can do with a row*, above): a
dropped row is never stored, and a locked one is kept by id with no text until
its key arrives. A stored message is the sender, the time, the text (body,
file names, link titles, a poll's question and options) and two marks: not
encrypted, and only on this device. No ciphertext, signature or reaction, so it
can draw a result and nothing more. Live messages, opened pages and
`SavedCopyRefresh`'s reads feed it as they come (`SearchFeed`). A message that
rings for a conversation not open is read by the download whatever the
conversation's notification level, at most once per conversation every two
minutes, so a busy channel costs each device one read in that time rather than
one a message, and a forged ring no more. Each device waits up to 30 seconds at
random first, since every one online hears a ring at the same moment. Unlike the saved copy it merges,
which is safe only because of the catch-up below.

**How much it keeps is the person's choice**, once for all conversations: the
newest 50 of each (the default), any number up to 100,000, or everything
(Settings → Search). It is a limit, and
whatever falls past it is trimmed. Every conversation this device can read gets
its newest page, opened or not. More than that is downloaded in the background
(`SearchBackfill`): one server at a time, one page of up to 500 in flight, a
pause between pages, a stop and a later retry on any refusal. Only text is kept; no file is
fetched. It always waits on a phone's low battery; a call, a game on a computer
and a phone's mobile data it waits out as the person chooses, by default the
game and the mobile data but not the call (`BackfillHolds`, Settings → Search).
It runs only while Rift runs.

**Deletes and edits reach it however long a device was away.** A delete used to
leave no trace, so each server now logs it (`message_tombstones`, written by a
trigger on `messages` and `dm_messages`; central's on its `dm_messages`), and
one call per server, `message_changes_since`, answers what was deleted and
edited in what the caller can read, and where each conversation's history now
begins (`SearchCatchUp`, at start, on reconnect and every ten minutes). Removal
by retention or the history cap, a deleted channel and a deleted account write
no tombstone. The log is swept after 90 days; a device away longer is told so,
and asks which of the ids it holds still exist instead. **A server too old to
answer gets no search at all** (`SearchSupport`): with no log, a message deleted
while a device was away would stay findable there, so nothing of that server's
is kept, and the app says "This server needs an update for search."
**Losing access drops what was kept**: leaving a server, being banned or
removed from it (the server stays on the rail, shut), and a channel the server
no longer lists as readable.

**What retention removed stays, marked "Only on this device".** A kept row
older than where its conversation now begins is marked, and opening it shows it
on its own, read-only, since nobody else can see it anymore. Two devices can
then disagree: one kept a message the other can no longer download. A server's
owner can choose instead that members' devices remove them too
(`servers.devices_follow_retention`, with a channel override; server DMs follow
the server). Central DMs are always kept past central's 30 days (decided Dec 11
2026): a record helps somebody being harassed.

**Opening a result** opens its conversation at that message, from a page read
around its id (`openAt`). A result whose message turns out deleted is removed
from the index there and then, which is also what covers the seconds after start
before the first catch-up.
A result names a mentioned member as the chat does: its `@names` are looked up
in the result's channel (`members_by_usernames`, as the open channel asks), once
per channel while the panel lasts. The server learns which names were asked
about, as it does when the channel is opened. A DM's are shown as typed, as in
its chat.

### Decisions locked in for day one
1. **Every message is Ed25519-signed by the sender** — a shared channel key must not allow
   member/server forgery. Unsigned history can't be retro-signed, so this ships with message v1.
2. **Wrapping duty**: inviter's client pre-wraps at invite time; all clients sweep a
   pending-key-requests queue on launch (covers members added while everyone was offline).
3. **Rotation races**: unique `(channel_id, key_version)` server-side; first insert wins,
   losers re-wrap the winner's key.
4. Messages table carries an `encryption`/key-version column from the start.

### Accepted limitations (document honestly, do not "fix")
- **Metadata is visible** to the server admin and host: who, when, where, how much — and, since
  August 2026, **who a message named** (`messages.mentions`). E2E covers content only. That
  column exists so the server can ring somebody whose channel is set to mentions-only without
  reading the message; the operator learns who was addressed, not what was said. Since console
  1.9.0, **which stored files a message carries** (`attachment_paths`), so its files can be freed
  when anyone deletes it. The server already saw each file's size, time, uploader and
  conversation, and the message that followed it; it still sees no name, type or byte of one.
- **What you are playing is visible** to each server the activity status reaches (Settings
  → Activity, *Show on*), while it is on: it
  rides in the presence entry, which is not sealed (§5, *The game you are playing*). Kept nowhere.
  It is signed, but a signature does not say when it was copied: for a day after you played
  something, a member who kept your entry can show it under your name again.
- **Anyone can make a member look online.** Presence takes any member's word for whose entry it
  is, and being online is not signed: proving it would mean re-signing every few minutes, and
  every presence change reaches everybody online, so on a server with 10,000 people online each
  re-sign would cost all of them a message. What an entry can say beyond that (a game) and where
  someone is in voice are signed (§6).
- **Reactions, pins and poll votes are visible** to the server: who reacted with what, which
  messages are pinned, and who picked which option *number* of a poll. The question and the
  options are sealed in the body (in the clear where a channel's encryption is off); the rules the server enforces (how many options, one pick or
  several, when it closes) are in the clear on the row (`messages.poll`). Members read a poll's
  totals only — `poll_votes` shows each member their own rows — which hides a ballot from the
  room, not from whoever runs the server.
- **A server's icon is public** [October 2026]. It sits in the project's public `servers`
  bucket, because the screen that opens an invite draws it before there is a session, so
  anybody holding its path can fetch it; avatars stay private. `servers.icon_url` holds that
  path and never an address: every member's app fetches what the column names, and
  `update_server` refuses anything but a path in the server's own folder (`ServerIcon`
  checks the same), so an admin cannot send every member to a host that logs them. The
  directory never fetches it: a listing carries central's copy (`DirectoryIconPublish`).
- **No forward secrecy — deliberate.** Static keys are what make "recover seed → recover history"
  possible; ratcheting would destroy that. This is a product choice, not an oversight.
- Search is a client-side index; automod is metadata-only; link previews are generated by
  the sender's client; mobile push is data-only + on-device decryption.
- **Deletes and "remove with the server" bind Rift's own apps only** [December 2026]. A device
  that read a message can keep it. Rift's apps drop a deleted message from search, and drop what
  retention removed where the server's owner asks (§4, *Searching messages*), but a modified app
  can ignore both. The server can only stop serving what it removed.
- **A Realtime ring is a claim, not a fact.** Members send on `server:<id>` (the `changed` and
  `sweep` doorbells) and co-members on `user:<id>` (DM typing), and Realtime checks a topic's
  rules once per join, not per event, so the database cannot keep a member from sending a
  `message` or `dm` ring of their own. The app only counts one into a badge, which the next
  count puts right; before it chimes, says or posts anything it reads the row the ring names
  (`announcedRow`) and speaks for that (review, Nov 23).
  Nor can it keep one from ringing a doorbell in a loop, so every app answers a server's
  doorbells at most every two seconds (`RingThrottle`, and `ServerTopicWatcher`'s gap): a flood
  costs each app one re-read in that time, and cannot hold off the answer to a real change either
  (security re-review, Nov 26).
  A `sweep` that announces keys already sealed names their channels, and an app showing none of
  them, or in another call, lets it go; one naming nothing still means "look" (`KeySweepDoorbell`,
  call-count review, Nov 26). A forged name only makes apps skip that one ring.

---

## 5. Voice, video & screenshare — [Implemented]

LiveKit, one room per channel, joined with a short-lived JWT minted by the edge
function that holds the API secret. A screenshare joins the same room under an
`_screenshare` identity suffix, so somebody sharing is two participants.

**A share only publishes, and a watch connection only receives.** A share token never
subscribes, since the roster leaves shares out and one that could would be a listener
nobody sees. The desktop watches a stream on a third connection, `_watch`
(`docs/gpu-codecs/STEP3_PLAN.md`), which subscribes, and so is never hidden: everyone in
the call sees it, and the app folds it into its owner rather than drawing them twice
(`ParticipantIdentity.isWatch`). The server keeps it tied to a device in the call. It
mints one only while the same device's voice connection is in the room, removes one whose
voice connection has gone as soon as LiveKit reports it (`livekit_webhook`), and again on
any roster read or watch mint, and moderation sets each kind's permissions as it was
minted (`rift-self-host` `API.md`, `get_channel_token`, `livekit_webhook` and
*Moderation has to reach the live room*). Verified Nov 2 2026 on the local stack: the
watcher was visible to the others, and gone 69 ms after its voice connection left.

**A stream is part of being in the call, never on its own.** A share is a
connection of its own, so the app holds the two together from both ends: the
sharer's share follows every join, region change and rejoin of its call, or
ends, and everybody else's app silences any share whose owner is not in the
room (`sharesWithoutOwner`), whatever the sharer's app did.

**A call belongs to its server, not to the selection.** It carries on while its
member reads another server, so everything it asks for — tokens, the key and its
rotations — and everything it draws and plays — faces, the soundboard, presence
— is the call's server's (`LiveKitState.currentServerId`, `CallServerScope`).
Following the selection was a real bug: the call's key work went to the server
being read, and the call stayed on a key the room had rotated off, connected
with no sound and no streams.

**Media is end-to-end encrypted** with the channel's own key — the same key the
text keyring seals per member — so the SFU forwards frames it cannot open. DTLS
protects the hop; this protects the room.

A **bot is audible and deaf at the same time**, which one shared room key cannot
express. Its key is `HMAC-SHA256(channelKey, "voicebot:v1:<botId>")`: every
member derives it and hears the bot, and the bot cannot run the HMAC backwards to
reach the channel key. Hearing the room is a separate grant, made per channel and
enforced by minting the bot's token without `canSubscribe`.

Two questions, two transports. **Who is in the room** is LiveKit's, because it
already knows. **What they may do** is the database's, because that is where
permissions live. Muting somebody for yourself is local state; muting them for
everybody is a row.

**A call can be clipped, and the call is told.** With clipping on, a Windows or Linux
client keeps the last stretch of what the call played to it, for a clip saved as a file
or added to a soundboard; the newest ten clips stay on the device, sealed like the saved
conversations. It keeps nothing until the call has its `clipping` attribute,
which every client shows as a mark by the name, with a notice when someone has it on and
when they clip. No permission forbids it, and Rift versions from before it show nothing
(`CALLS.md`, *Clipping a call*).

### Hiding your voice from somebody — [Implemented October 2026]

"Hide my voice from them" is the other direction from a mute for yourself:
they stop hearing you, in every call, until you take it back. It is this
device's setting (`AppState.voiceHiddenFrom`), and nobody is told. **The SFU
enforces it, not their app**: your app hands LiveKit an allow-list of who may
subscribe to your tracks (`VoicePrivacy`), naming a hidden person for
everything but your microphone, so a modified app hears no more than a stock
one. The microphone waits for the first list, and across a full reconnect it
sends silence until the new session has one. They still see you in the call,
and your speaking ring, and it rests on the server's LiveKit doing as told.
Verified Oct 14 2026 (`TESTING.md`; the detail is in `CALLS.md`). The same
list hides you from everyone but one person for a single call ("Talk only
to {name}", `LiveKitState.voiceOnlyFor`), and "Mute all except {name}" is its
local counterpart.

### Encoding a share on the GPU — [Implemented October 2026]

A share's picture is encoded on the GPU wherever it can be, because a game is
using the CPU. LiveKit's Rust SDK has no hardware encoder on Windows, and the
NVENC encoder it has on Linux is built from NVIDIA's samples, under a licence
the GPL client cannot carry. So Rift encodes H264 itself and hands LiveKit the
finished frames (`rust/src/screenshare/encoder/`): through FFmpeg's GPU
encoders — NVENC, AMF and Quick Sync on Windows, NVENC and VAAPI on Linux —
built into a library of its own (`native/ffenc`), since libwebrtc carries
Chromium's FFmpeg under the same symbol names. Media Foundation, which ran past
WebRTC's target whenever the picture cost more, was dropped on Oct 28 2026. On
the Mac the same path runs on VideoToolbox's hardware encoder, its pictures
taken on the GPU from ScreenCaptureKit (`encoder/videotoolbox.rs`,
`capture_sck.rs`); built, not yet driven on a Mac (`CALLS.md`, *On the Mac*).

- **H264 is only ever encoded by the GPU, never by Rift.**
  The reason is patents: H264 is licensed through a pool the GPU makers belong
  to. VP8 and VP9 are royalty-free and stay on the CPU. Without a hardware
  encoder, or if one fails mid-share, the share goes out as VP9 and the user
  is told. Auto, the default, picks H264 where the GPU encodes it and VP9
  otherwise, or where sharpness was asked for.
- **AV1 is parked**: no viewer gets it encrypted, because LiveKit's Rust SDK
  does not negotiate what the server needs to find an encrypted AV1 keyframe
  and its JS SDK refuses to encrypt AV1 (found Oct 5 2026 with Media
  Foundation's AV1, since removed). When that changes, AV1 would come from
  FFmpeg's GPU encoders like H264.
- **What LiveKit's encryption leaves readable has to be enough.** Its frame
  cryptor leaves only an H264 frame's first bytes in the clear, and a receiver
  reads the keyframe's PPS id from them. Several encoders write it past that
  point, so a share rewrites such a keyframe's header before LiveKit sees it
  (`h264::with_readable_pps_id`); unrewritten, viewers dropped pictures each
  time somebody joined.
- **A GPU encoder is held to WebRTC's target before it encodes** (`RateGate`),
  since WebRTC drops no pre-encoded frames: on a slow link the picture would
  fall behind its sound. A slow link gets fewer frames, never late ones, and
  a share that keeps losing them steps down to a smaller picture or an even
  lower frame rate, in the priority's order (`StepDown`), as WebRTC does with
  a picture it encodes itself.

### Regions — [Implemented September 2026]

A server may run several LiveKits (`livekit_nodes`) so a call is held near the
people in it. **A room lives on exactly one node** — the open-source server has
no cross-node media — so this is never "each person connects to their nearest".
It is one decision, made when the room opens: the live room if there is one, else
the channel's pin, else the region the opener's client measured as fastest, else
the default. Everyone after goes where the call already is. `servers.livekit_url`
survives as the default node's mirror, so nothing written before regions changed.

### 1:1 calls in server DMs — [Implemented September 2026]

Two members who can already message each other can call. The room is the call
(`dm-<callId>`, named apart from channels so it never shows up where rooms are read
as channels), and it reuses everything a channel call has: controls, sharing,
regions.

**Its media key comes from the pair's DM key** — `HMAC-SHA256(dmKey,
"dmcall:v1:<callId>")` — which the server never holds. So unlike a channel call,
where the admin can hold the key like any member, **a DM call is private from the
server's operator.** That holds only while the other person's key is really
theirs, and the server is what hands it over, in the call's own row. So the app
treats that key the way a conversation does. It records it as theirs, which
puts a change in front of the person in the conversation. A contact whose
safety code was compared, and whose key has changed since, cannot be called or
answered until the code is compared again (`KeyCheckGate`'s rule for sending).
What the server does keep is the call record — who called
whom, when, whether it was answered, how long — because that is what rings the
other side and draws "Missed call" in the conversation. That is metadata, and
visible like the rest.

A call follows the DM rules exactly: only an open conversation (a request has to
be accepted first), never across a block, not while timed out, not without
`CONNECT`, and at most five unanswered calls to one person an hour. The client
rings for 30 seconds; the server allows 45 so an answer given at the last moment
still lands. A decline, or the caller giving up at 30 seconds, sends
`end_dm_ring`, which ends the call only while it is unanswered, under the lock
an answer takes, so one answered on another device is left alone (a server
before console 1.9.0 has only `end_dm_call`, which ends a call in any state, and
the app asks first there). A ring is timed
from when the device first heard it, never against the row's `started_at`,
because a device's clock that disagrees with the server's dropped every ring. Central (friends) DMs have no calls, because central has no LiveKit.

### Soundboard — [Implemented September 2026]

A press is a data message on the call's LiveKit channel, not audio and not a row.
Every listener fetches the clip once, caches it and plays it locally — so the
audience is exactly the call, and "turn their soundboard down" is a real control
rather than a request. The cooldown and length cutoff are applied by the
*listener*, because a limit the sender honours is one a modified client deletes.

### The game you are playing — [In progress December 2026]

Rift can tell which game is running on the computer, and what it is called
(`rust/src/games`, `RunningGameCubit`): a Steam game by the library folder it
runs from, named by the library's app manifest; another launcher's game by the
folder that launcher records for it (on Windows Epic's manifests, and Windows'
list of installed programs for GOG, Battle.net, Ubisoft, EA, Riot, Rockstar
and Amazon, read the way Playnite reads it; on Linux Heroic's lists, and a GOG
game's own info file; anywhere, games added to Steam by hand, counted only
when Steam started them, since anything can be added); an Xbox app game by its
`XboxGames` folder; a few others by program name. A Steam game folder moved
elsewhere through a link counts as its game. It reads the running
programs and what the launchers record, and only while you are in a call or
have the activity status on; on
Linux and the Mac a program is looked at again when it becomes another
(`exec`, as launch scripts do), and when the scans stop what they kept is let
go (on Windows, a handle to each process). With
several games running, all are known, the one started last first. Nothing about
it leaves the computer by itself, nor goes in the app's log: each feature built
on it (what a share shows,
an activity status, a "Share this game" button, CS2's dead players) says what
it sends and to whom. Windows, Linux and the Mac; Linux sees Proton and Wine
games through the Windows program Wine runs, on Linux where Wine loaded it
from when it is inside a prefix (`C:`). Discord's list of detectable games
is not used: it is Discord's data, behind terms that forbid taking it.

**The activity status** (#25; Windows, Linux and the Mac publish, every
client shows). With "Show what I'm playing" on (off by default), the game's
name, and only its name, goes in your Realtime presence entry on every server
you are on that "Show on" reaches: all of them, all but the ones you pick, or
only those (`PlayingReach`, `AppState.showsPlayingOn`; a server joined later is
in under the first two and out under the third). It goes through
`ActivityStatus` and `ChannelPresenceCubit.watchPlaying`, beside who you are. Members see a controller on your avatar in the member list, with
the game under your name, a controller on your row in the voice list (in a call
or not) whose tooltip says "Playing <name>", and "Playing <name>" on your card. It is not
sealed, as presence is not: the server reads it too. Nothing keeps it: the entry lives in Realtime's memory and goes when the
game closes, the setting goes off, or the app does. A change is one more
rationed presence publish (`PresenceRation`); games start and stop too
seldom for that to matter. What another app says is cut to 64 characters. Driven on Linux
Dec 8 2026 with two clients (`TESTING.md`).
Presence takes any member's word for whose entry it is, so the game is **signed**: with
your sign-in key for that server, dated by the server's clock, when it changes and again
after 20 hours (`SignedGame`, `ClaimSigner`, `WIRE.md` §9). Others show it only with a good
signature at most a day old, checked against the key the member list holds for you. A member
can no longer put a game under somebody else's name; the most a copied entry can do is bring
back one they really played that day. Being online is not signed — proving it would mean
re-signing on a timer, and every re-sign reaches everybody online. Driven Dec 9 2026 with
two clients: a real game showed on both, and an entry another member tracked with a made-up
game and signature showed none (`TESTING.md`).

**CS2's dead players** (Windows and Linux). With "Know when players die"
on (Settings → Activity, apart from "Show what I'm playing"), Rift writes a Game State Integration file into CS2's `cfg` folder, and
CS2 then posts the state of the player on your screen to Rift, on this computer
only (`Cs2Receiver`, which listens only while you are in a call with CS2
running). Rift turns that into dead or alive (`Cs2DeathWatch`) and tells the
call in a sealed data packet; nothing else from the game leaves the computer.
Each listener's Rift lowers or mutes dead players by its own choice and the
sender's (`deadVolume`): a choice for one person, from their menu or profile,
is what that person is heard at, and the one for everyone meets the sender's
with the quieter winning. Only a listener playing CS2 beside the call
too hears anyone lowered, by either choice, so you can mute others for
dying only while they can do the same to you. It is applied as a hold of their voice like your
own mute of them. How it travels is in `CALLS.md`, *CS2's dead players*.

**What a share shows** (#24): a whole screen, an app's window or a game
("Playing …"), its icon, and whether it has sound, on the share's tile (a
game by its name alone), on the sharer's card and in a "started sharing"
toast; never a window's title. The
sharer seals it under a key derived from the channel's
(`VoiceKeys.forShareAbout`) and it rides the share's connection as an
attribute, the `here` broadcast and the server's roster read, so channel
members read it before joining and the server and LiveKit carry ciphertext.
There is no switch for it (`CALLS.md`). How it is named, sealed and opened
is in `CALLS.md`, *What a share says it shows*.

### In depth

`CALLS.md` holds the rest, with the measurements and bugs behind each choice:
what a share sends and to whom (dynacast, and one picture rather than
simulcast), how a shared window's sound is found on Linux and the Mac, the GPU encoders
maker by maker, how the desktop plays a call out and its 15 kHz ceiling, why
audio and stream pictures this client is not using are held rather than unsubscribed, Windows
turning other apps down, and the speaking indicator.

---

## 6. Threat model summary

| Adversary | Identity/seed | Backups | Group chat | DMs | Voice |
|---|---|---|---|---|---|
| Network observer | safe | safe | safe (TLS) | safe | safe (SRTP) |
| Central server / its host | safe (E2E) | safe (E2E) | n/a | n/a | n/a |
| Self-hosted server's hosting provider | safe | n/a | safe (E2E) | safe | safe (E2E) |
| Self-hosted server admin | safe | n/a | readable (they're a member anyway); in a channel with encryption off, readable without joining, which every member is shown | **safe** | channel calls: accessible · DM calls: **safe** |
| A member, later banned | safe | n/a | what they read while a member; nothing the server sends after the ban, and nothing under the next key, which a ban brings within the hour (§4, *The key chain*). A bad key link they mint costs newcomers the history below it (§4, *The key chain*) | safe | ends at the ban |
| Central server / its host, for a link that needs a Rift account | — | — | sees that an account asked to join that server (the request; nothing kept) | n/a | n/a |
| Two self-hosted servers comparing members | each identity is per server | n/a | an account's tag differs on every server, so tags cannot be matched | n/a | n/a |
| Device thief (no password) | Argon2id + secure storage | — | newest page of each channel opened, sealed under the seed (§4, *Saved on the device*); the text kept for search — by default the newest 50 messages of every conversation this device can read, up to all of it, including what servers have since removed — sealed the same way (§4, *Searching messages*); the newest ten call clips, sealed the same way (`CALLS.md`, *Clipping a call*); the avatars and icons drawn in the last month, in the clear | same | — |

An update is code that runs with everything above, so it has its own guard
(§8): the GitHub releases it comes from are not trusted, only the release
key's signature. On the Mac the release certificate is a second key of the
same weight: whoever holds it can sign an app macOS gives Rift's microphone,
camera and screen-recording permissions, and whose keychain prompt for Rift's
seed looks like the one after any update, so it is kept like the release key,
and a release signed with any other is refused (§8, *The Mac app's signature
is its identity*). A downloaded model is pinned by its SHA-256 in
the app instead (§8, *Downloaded models*), so it is exactly as trusted as the
app that asked for it when it lands. After that a file already on the device
is checked by its length only (`ModelRepository.present`), and ONNX Runtime
is code: another program of the same account could put a library of the
same length in its place and run inside Rift. On Linux and Windows that
program could already read what Rift can. On the Mac it could not, since the
microphone, camera, Input Monitoring and keychain grants are Rift's own; but
the Mac app is not hardened (§8), so `DYLD_INSERT_LIBRARIES` gives such a
program the same, and hashing the library before each load would not close
it alone (review, Dec 5 2026).

CS2's dead reports (§5) are a claim each person's Rift makes about
themselves. A report counts only from the connection that sent it and only
about that person (`DeadSignal`, `deadReportOf`), so a member can lower or
mute nobody but themselves, and only for listeners who chose to. CS2 posts to
a port on the loopback address alone, and a post counts only with the token in
the file Rift wrote; another program of the same account could read that file
and have your own Rift say you are dead, which only makes you quieter to
others, as you could yourself. What the call learns is when you die and come
back; the game, the map and everything else CS2 sends stay on the computer.

What a share shows (§5) is readable by every member of its channel, in the
call or not, as the share itself is not: someone allowed in the channel can
see "Playing Counter-Strike 2" without watching. The server and its LiveKit
see an opaque string, whose length says only roughly how long the name is
and whether an icon came with it; the server's admin, a member, reads it as
they read the channel. The text is bound to the
connection it was sealed for (`who`), so a member cannot copy one share's
description onto another's, and in a call only what a person's own
connections carry is read for them. Outside the call it arrives in the `here`
broadcast, which names its sender in its payload, so the broadcast is **signed**
with the sender's sign-in key and dated by the server's clock (`HereTrust`,
`WIRE.md` §9): a description shows only from a signed `here` no more than two
minutes old and newer than the last one taken from that person. A member who
holds the key can no longer put one under somebody else's name, and one replayed
after the person moved changes nothing. An unsigned `here` from an older app or
SDK still places its sender, never with a description.

So what one member can say about another, in presence and on the voice topic:

| Claim | Signed | A forger can |
|---|---|---|
| Online | no | make anybody look online while the forger is connected (§4, *Accepted limitations*) |
| The game they play | yes (`SignedGame`) | nothing new; bring back a game they played in the last day |
| Where they are in voice, and what their share shows | yes (`HereTrust`) | nothing, to a reader that has taken a signed `here` from that person since the app started; until then (the changeover, below), place them in a channel with no description |
| Their name | — | nothing: names come from the member list (`MemberNames`), never from presence |

The changeover: unsigned `here`s are still taken (`HereTrust.acceptUnsigned`) so
apps and bots from before signing keep showing in the voice list, except from
somebody whose signed `here` a reader has already taken. A release after the
bot kits sign turns that off. Driven Dec 9 2026 with two clients and a bot:
forged `here`s for a member, with a made-up signature and with none, moved
nothing; an unsigned one placed a member who had sent no signed one, with no
description (`TESTING.md`).

TLS on Windows trusts Mozilla's roots as well as Windows' own
(`TrustedRoots`, `assets/certificates/mozilla_roots.pem`). Windows fetches
many of its roots only when its own TLS first needs one, which Dart's never
sets off, so a site whose root had not been fetched failed to connect: on
Nov 15 2026 every model download on a Windows 10 PC, against github.com's
Sectigo root. The list is the one browsers and the Rust updater already trust,
and a root a company put into Windows still counts.

---

## 7. Moderation — [Implemented September 2026]

Two kinds, run by different people, and kept apart on purpose.

**On a server, by its own moderators, in the app.** A member can report a message
or a member. A message report copies the **sealed envelope** — ciphertext, nonce,
key version, signature, author — never the text, so the database still holds no
plaintext; a moderator's client opens it with the channel key it already holds and
checks the signature. That makes a report unforgeable, and it survives the author
deleting the message. A member's message sent in the clear (a command, or a
channel with encryption off) is checked against their signature in the same way;
only a webhook's, which names no person, is shown as it came. A signature that
holds over a body this device's key will not open is drawn as locked, not as a
forgery (verified Nov 22 in `reported_message_opener_test.dart`). The reporter is never named to the reported. Server DMs
cannot be reported as messages, because their key belongs to the pair; the person
can be, with a note.

A report ends in one of: delete the message, a **time-out** (no posting, editing,
reacting, pinning or starting calls, up to 28 days, and it ends by itself), a ban,
or dismissal. Review and time-outs are permissions of their own (`REVIEW_REPORTS`,
`MUTE_MEMBERS`), and nobody can ban an admin or someone who can ban.

A **kick** (`KICK_MEMBERS`) is a ban that the member's next invite lifts. The
server enforces it exactly as a ban — the same flag, so the same policies, key
rotation and call teardown — and takes their roles and private-channel seats, so
they come back as a newcomer under their old name, with their messages. Banning a
kicked member makes it permanent; nobody can kick an admin or someone who can kick
or ban. A bot is kicked the same way, and also loses the channels it could read and
the calls it could hear; only a new bot invite brings it back (`BOTS.md`). It is
offered wherever a ban is, a voice participant's menu and an
open report included, and a report closed by one is recorded as `kicked`.

**Permissions per channel** [Implemented November 2026]. A role's bits are the
server's, and a channel can allow or deny a role (`@everyone` included) any bit
that means something inside it — posting, files, reactions, `@all`, polls, pins and
deleting others' messages in a text channel; joining, speaking, sharing, the
soundboard and summoning a bot in a voice one (`channel_overrides`). The
`@everyone` row applies first, then all the member's roles together, allow winning
between them, and an administrator holds everything. Never who can *see* a channel:
that is a private channel's member list, because it decides who holds the key. The
server works the answer out where it is asked (`app.channel_permissions_of`) and
enforces it, the call's microphone included (`get_channel_token`). A voice
channel's rules are saved through an edge function (`set_channel_override`) that
gives or takes the microphone and the soundboard of whoever is in the call at once; the rest is asked
at the next join or share. The app is told its own bits per channel
(`my_permissions`) only to hide what would be refused.
Where a member can't post they can't edit either (`messages_update_own`; a bot
still redraws its own panel), and a clip is sound in the call, so the soundboard
needs Speak as well as its own bit and Listen-only takes it. A press is a data
packet the server never sees, so the server holds it back at LiveKit instead: only a
connection with both bits may send data (`canPublishData`). A press is the only packet
a member sends: the "clipped the last minute" notice (`rift.clip`) comes from the
server (`note_clip`, console 1.9.0), which checks the clipper is in the call, so a member
without the soundboard is announced too and a member's own notice is not believed. A DM
call's token (`get_dm_call_token`) asks the same two bits of the server, which has no
channel there to override them (before 1.9.0 it gave every DM call connection data). A call token is good for an hour and says what was true when it
was minted, so every join is checked again against the rules as they are now
(`livekit_webhook`): an app that kept an old token and rejoined with it is pushed back
to muted, Listen-only or without the soundboard, or removed if the server would no
longer let it in at all. The app itself keeps no token: every join, rejoin and Retry mints
one (`LiveKitCubit`, since Nov 25 2026), because the mint is also what names the node a
call is on, and a kept token could open a second room of the same name on a node the
call had left. Blocking files is only as strong as the file's name: the
server checks the channel an upload is named for, but the message linking it is
sealed, so a file uploaded under another channel can still be linked here. The
editor shows a file, a poll, `@all`, sharing or the soundboard blocked while what it
needs is, without storing it (`ChannelOverride.needs`).
An `@all` is the row's flag, not the words: the body is sealed, so the server can
only drop `mentions_all`, and the app highlights and announces `@all` where the row
kept it (`ChatMessage.mentionsAll`, `Mentions.mentionableFor`).
Whoever manages a channel edits it, and only with bits they hold, on roles below
their own. Verified Nov 13 2026 by the policy suite, and driven through the app
on Nov 14 2026 with three Linux clients (`TESTING.md`); summoning a bot was not.

**Leaving** a server is a kick by your own hand (`leave_server`), so it is enforced
the same way and lifted the same way: you drop off the member list and out of the
member cap, lose your roles and private seats, and any new invite brings you back
as yourself. `users.left_at` marks it yours, which keeps you off the banned list a
moderator reads and tells your other devices to drop the server rather than show it
shut. A report about you then says you left, and is never closed as a kick
(`resolve_report` checks, from console 1.9.0); a reviewer bans you or dismisses it. The owner cannot leave without handing the server on; for them, and on a
server too old to ask, leaving only forgets the server on the device.

**A link that needs a Rift account** [Built November 2026, driven live Nov 16 2026: see `TESTING.md`].
A privacy-mode identity is a fresh seed, which costs nothing, so a ban alone stops
one identity and none of the next. An admin can mark a link — the directory
listing's, or one they mean to post — as needing a Rift account
(`invites.needs_account`; only an admin, and the database enforces it). Joining
through it, the app asks central for a **pass** (`server_pass` on central): five
minutes long, signed by central's Ed25519 key, naming the server and the identity
joining, and carrying a **tag**, a keyed hash of the account's email (Gmail-style
aliases merged) and the server. `register` checks the signature with central's
public key, built into the server's functions, and that the pass names the
server's own address (central makes the tag from the address it is given, so any
other would be a tag nobody banned) and the key the caller signed in with. So the
server never sees the email, the tag differs on every server so no two can match
their members, and a copied pass is useless to anybody but the identity it names.
Whoever holds a pass can read its tag, though, so the app hands one only to the
address it names: a link that reaches the server another way is joined, whole, at
the address the server's `resolve_invite` gives as its own, and only if the same
server answers there with the same invite (`joinAddress`). Somebody who joined at
the link's address before tries there first, with no pass, since the server lets a
member back without one and their profile is there; only a refusal for want of an
account sends the join on. Otherwise a server could
name another's address and collect the tag that one keeps for the account, linking
the person's identities across the two (found in the Nov 16 2026 review; pinned by
`test/server_pass_address_test.dart`). The server keeps the tag where no member can read it; a ban keeps it too
(`banned_tags`, which outlives the member row), so the account stays out whatever
identity it comes back as. A kick does not keep it. The same account arriving with
a new identity (its seed lost and made again) takes its old membership over, the
old identity leaving as `leave_server` does but keeping its tag, so banning either
bans the account; the owner's is never taken over. Somebody already a member, who
left on their device, comes back through the link as before, account or not.
This is the one place central and a self-hosted server meet over a person, and only
where an admin asked for it: central sees which server an account asked a pass for,
keeps no record of it, and the join screen says so. Links made by members still let
privacy-mode identities in.

**DM spam** is the member's own call. Each member chooses, per server, who may
start a conversation with them: everyone, *ask me first* (a first message waits as
a request — no ring, no push, one message until accepted), or nobody new. Existing
conversations are never affected. A block is silent: the blocked member can no
longer message or call you, and a call already ringing between you ends. The
server also caps how many *new* conversations one member may open an hour. These
rules are enforced by the database, so a modified client cannot step round them;
`API.md` lists what each refusal says.

**Central's public directory is moderated elsewhere.** Reports against listed
servers and bots are reviewed on a separate site with its own accounts and
two-factor sign-in (`rift-admin`). Admin tools never ship in the app: a client
anyone can download is the wrong place for a door only moderators should see.
The same site lists every Rift account, for the same moderators: handle, the
sign-up email, when it signed up and was last active (a sign-in or a session
refresh), and what it lists in the directory (`moderation_accounts_page`). That is
what central already holds about an account; nothing is collected for it.

---

## 8. Updates — [Implemented October 2026]

The Windows, Linux and Mac apps replace themselves with a newer release
through Velopack (`rust/src/updater`). The release workflow packs each
platform with `vpk`: an installer that puts Rift in the person's own folder
(no administrator prompt to install or update), an AppImage, a `Rift.app`
carrying Velopack's `UpdateMac`, and for each a full package, a delta from the
release before, and a feed, `releases.<channel>.json`, listing every package
with its size and SHA-256 (the Mac's driven on a Mac Dec 2 2026, from a
local feed). Installed
copies list the last hundred GitHub releases and read the feeds of only those
newer than themselves (the deltas from here to the newest), so a check that
finds nothing is one request.
The whole check has a minute; a GitHub too slow for that, or erring, fails it,
since passing over a release it could not read could answer "up to date" with
a newer one out (verified Nov 10 2026: local slow and failing servers in the
tests, and one real check from 2.0.0 that found 2.1.0-beta.1 in 3 s). Copies
download the newest in the background, and
replace themselves when the person restarts, or at the next start. A check
the person makes in Settings only finds: the download waits for them. Rift
fetches the packages itself (`rust/src/updater/transfer.rs`) rather than
through Velopack's download, so the person can pause one — the connection is
let go and the rest asked for with a `Range` request — resume it, or cancel
it, which the background check then respects for that version. A connection
that goes quiet for 30 s or is cut is asked again for the rest the same way,
a few times in a row before the download fails; a failed check or download is
tried again in half an hour. Turning betas off stops a beta on its way and
throws away one waiting for a restart. On Linux the packages are kept in the
person's own data folder (`velopack/<id>/packages`), not Velopack's
`/var/tmp/velopack`, which every account on the computer shares: a package
already on disk is put in place at the next start without any check, so a
folder another account can write to is one it could plant code in.

**The feed is the trust boundary.** Velopack refuses a package that does not
match the feed, so whoever writes the feed chooses the code — and GitHub, or
anyone who gets into the account that publishes there, could write both. So a
feed counts only with `releases.<channel>.json.sig` beside it: an Ed25519
signature over `rift-update-feed-v1\n<channel>\n` and the feed's bytes, by a
key in `RELEASE_KEYS` (`rust/src/updater/signature.rs`). The private half is
kept in the release manager's keyring and nowhere else; `scripts/sign_release.sh`
signs a published release's feeds there, and until it has, no copy is offered
that release. It refuses to sign a release with a key that release's
`RELEASE_KEYS` does not hold, which would pass its own check and be skipped by
every copy. Whether a release is a beta is GitHub's word, which nobody signs,
so a copy without betas also leaves out any package whose signed version is a
pre-release. The channel is in the message so one platform's feed cannot be
passed off as another's. Losing the key means no copy can be updated again
without a reinstall, so it has an offline, passphrase-sealed backup
(`scripts/release_key.sh export`); a replacement key is added to
`RELEASE_KEYS` beside the old one, and only used once enough copies carry it.

A copy not installed by Velopack — a build run from its folder, the
`.tar.gz`, the Program Files copy the old Inno Setup installer made, a Mac dev
build — cannot update itself and says so in Settings. Neither can a Mac copy
opened where it was unzipped from a browser's download: macOS runs it from a
read-only copy at a new path each time (App Translocation), so Rift asks for it
to be moved into Applications first (`rust/src/updater/mac.rs`). On the Mac the
packages are Velopack's own `~/Library/Caches/velopack/<id>/packages`, the
person's own. On Windows the first start of a
Velopack copy offers to remove that old copy, behind one administrator
prompt (`windows/runner/velopack_hooks.cpp`).

**The Mac app's signature is its identity.** macOS ties Rift's keychain items
and its microphone, camera and screen-recording permissions to the app's
designated requirement, so every Mac release is signed with the same
certificate of Rift's own (`scripts/mac_release_cert.sh`), kept in the release
manager's keyring beside the release key, never in CI, and its requirement
names that certificate: `identifier "com.codingfries.rift" and certificate
leaf = H"<its SHA-1>"`. Signed with another, an update would be a new app to
macOS, without the permissions and unable to read the seed. So the
certificate's SHA-256 is pinned in the repository
(`macos/release_certificate.sha256`), and `scripts/sign_release.sh` refuses
to sign a release's Mac app with any other, as it does for the release key.
Whoever holds the certificate can make an app macOS treats as Rift, so it is
a secret like the release key. CI packs the app unsigned and the release
manager's machine signs it, then makes its package, delta and feed
(`RELEASING.md`, *The Mac app*). The certificate is not Apple's: Gatekeeper
warns on first open, and joinrift.app says how to open it anyway.

### Downloaded models — [Implemented November 2026]

The models are not in the installers: they were most of the download, for
features only some people use. Each is fetched the first time something needs
it and kept in `models/` beside the profiles, shared by every profile on the
device and left in place by an update (`ModelRepository`). `ModelCatalog`
lists them, and `ModelDownloads` says which a start fetches unasked; so far
that is the picture classifier, at the first start, while the person is still
signing in. Until it is on the device, pictures are shown without a check.
Downloads run one at a time in the order asked for, so it is queued before the
settings are read (`ModelRepository.fetchFirst`): reading them turns the saved
noise model on, which asks for its own files, and on Nov 15 that put DPDFNet's
25 MB ahead of it at a real first start.
DPDFNet's weights for Ceva's runtime come next on a desktop, since DPDFNet is
the default noise model: `NoiseFilter` asks for them the first time it puts
DPDFNet on, and hands them to the Rust library, which hands them to Ceva's
(`native/dpdfnet`). A computer where Ceva's
runtime cannot run (no AVX2 and FMA, or any Mac: Ceva's is x86 only) fetches
ONNX Runtime and the models as ONNX files in their place, which the Rust
library opens from where they landed; nothing of ONNX Runtime is in the app.
It is the one file fetched that is code, so it is fetched on the desktops alone,
each its own build (`ModelCatalog.onnxRuntime`; the Mac's is Microsoft's
`osx-arm64` library from its NuGet package, driven on a Mac Dec 1 2026 from a
local copy, and on the `models` release since Dec 5 2026): a phone
downloads only data, as Google Play requires. The Mac app is neither sandboxed
nor hardened, so it loads a library it did not ship. RNNoise's weights are not in
the runner either: they are fetched the first time RNNoise is put on, or when
it stands in for a DPDFNet that cannot load, and handed to the runner
(`rift_noise_filter_set_rnnoise`). While a model's files download, or after
they failed to, Standard stands in: libwebrtc's own suppressor, which a call
gets by rebuilding its microphone track (`NoiseFilter.inEffect`,
`AppState.noiseInEffect`). For DPDFNet, RNNoise stands in instead when its
weights are on the device already; RNNoise is never fetched just for that.
Once the model is on, the call rebuilds the track again without the built-in
suppressor, by itself. Switching between models rebuilds nothing: they run in
the runner, under every track at once. A DPDFNet that cannot load says so in
settings, with what stands in (RNNoise, or Standard if that fails too).
While a model downloads, a chip beside the window controls counts it up
(`ModelDownloadChip`, from `ModelsCubit`), and one that failed says so there
and tries again when pressed; the noise setting says the same of its own
model, with what stands in meanwhile. Phones have no title bar, so their
list's top bar carries a ring instead (`ModelDownloadMark`).
The web keeps fetching its copy from beside the app (`scripts/build_web.sh`).

This is the one request a start makes that is not to a server the person
chose or to central: a plain `GET` to the GitHub release `models` (none once
the files are here), carrying nothing about the person or the device.
GitHub, or anyone in the account, can serve any bytes there, so it is not
trusted: the app pins each file's SHA-256, and a file is renamed into place
only after it matches, written to the disk first. A file found the wrong
length at a later start, or one the runner refuses, is deleted and fetched
again. A broken download keeps what arrived and carries on
from there with a `Range` request; one that fails is asked for again when the
model is next needed, at most once a minute. The release only gains files
(`scripts/upload_models.sh` adds them and prints the pinned entry): a new
version is a new name and hash, so an update fetches it and an older copy
keeps finding its own. The release's tag, `models`, is in the Forgejo
repository too: the GitHub mirror is pushed from there and loses any tag
Forgejo lacks, and GitHub turns a release whose tag is gone back into a draft
that nobody signed out can download. That happened on Nov 15 2026, and the
script now refuses to upload while either is so. The version an update no longer uses is deleted once
nothing has touched it for two weeks, since another build on the same device
may still be using it. Verified Nov 15 2026 against a stand-in server in the
tests (resume, a server that ignores the range, a dropped connection, a bad
hash, cleanup), and against the real release with a Linux debug build: the
first start fetched the file and it matched its hash, the second fetched
nothing. Not yet seen: the classifier scoring a picture from the downloaded file.
DPDFNet's weights the same way on Nov 15, from a local server and then the
real release: the first start fetched both and loaded the models on Ceva's
runtime, the second fetched nothing. ONNX Runtime and the ONNX models the
same way, from the real release on Nov 15, with Ceva's runtime refused, and
RNNoise's weights too, picked in settings: "Loading RNNoise…", the download,
RNNoise in effect, and nothing fetched at the next start.
`test/model_catalog_test.dart` holds the catalog against the upload script, so
the app never pins a file the release does not get, and the models kept in
this repository against their pins.

## 9. The app's log and bug reports — [Implemented October 2026]

Every session writes a log, so that someone whose share stopped or whose app
closed can send what happened. **Rust owns the file** (`rust/src/logging.rs`):
its own `log::` lines, Dart's `HelperMethods.printDebug` lines (through
`write_log_line`), panics and the errors nothing caught (`AppLog.catchErrors`)
all go into it, each written the moment it arrives. A crash in native code
therefore loses nothing it had buffered, and the last lines before it are the
ones that survive. Until Dart names the folder at startup, lines wait in
memory. Rust's lines are kept from `info` up.

One file per session, `rift-<UTC time>-<pid>.log` in the profile's `logs`
folder (Local AppData on Windows, the XDG data folder on Linux, the app's
own folder on Android), the newest ten kept. A crash is reported from the
session after it, so the one before has to survive a restart. A file past
8 MB is moved to `.old.log` and started again, keeping a long session's
latest lines. The web has no file: its last lines stay in memory for the tab.
Rust's own lines on Android go to logcat only, because flutter_rust_bridge's
logger there is not ours to tee. On macOS its logger reached only the unified
log, so Rift's own takes its place there, as on Linux and Windows (not yet
driven on a Mac).

**A native crash writes nothing of its own, so Rift writes it down**
(`rust/src/diagnostics/`). A crash in a GPU driver, FFmpeg or libwebrtc ends
the process mid-line, and its log just stops; what tells a driver's crash from
Rift's is the module it died in, and finding that used to mean asking the
person to dig it out.

- **Windows** keeps its own record. Each session, as it starts, reads the
  Application log, which needs no elevation, for Rift crashing
  (`Application Error`, event 1000) over the last 14 days, and writes the
  newest five into its log: the faulting module and its version, the
  exception, the offset, and the process id, which names the crashed
  session's file. That names only the innermost module, which for a
  friend's H264 share (Oct 23 2026) was `memset` in `ucrtbase.dll`: bad
  bytes, but not whose. So a last-chance exception filter also writes the
  crash as it happens, into the crashing session's log: the exception, the
  address it read or wrote, and the stack, unwound from the exception's own
  context with the unwind tables every x64 module carries, MinGW's FFmpeg
  included. Then it hands the crash to the filter before it, and Windows
  records it as before.
- **Linux, Android and macOS**: Linux keeps nothing every system has, and
  macOS keeps its report where the person would have to find it
  (`~/Library/Logs/DiagnosticReports`), so a signal handler writes the crash
  into the crashing session's own log, which the next session's bug report
  carries: the signal, the
  faulting address, and the stack as far as it unwinds, each frame a library
  and an offset. Inside a handler it may take no lock and allocate nothing, so
  each line is made on the stack and written straight to the file's
  descriptor, with an alarm in case the unwinder hangs. Then the signal goes
  on to what had it before: the default action, which ends the process as
  before (macOS then writes its own report), or Android's debuggerd, which
  still writes its tombstone. On a Mac mini (Dec 1 2026), `kill -SEGV`
  ended the app with the lines in its log, the handler's frames and
  `_sigtramp` first; macOS writes no report of a signal another process sent,
  so its own report after a real fault is not yet seen. ART's own
  faults (its null checks) never reach it. It runs on the thread's own
  stack, not an alternate one: those are a few kilobytes, and formatting a
  line overflowed one. So a stack overflow still ends the process unwritten.

An offset in Rift's own Rust library is read back with `addr2line` (Linux) or
its PDB (Windows) from the same build. FFmpeg is built without debug
information, so `native/ffenc/build.sh` writes a linker map beside its library,
naming the function at each offset, as `native/dpdfnet/build.sh` does for
Ceva's runtime for DPDFNet, and the release workflow keeps the Windows
maps and PDB with the run (`RELEASING.md`).
- **Android** also records why each run ended (`ApplicationExitInfo`, Android
  11 and up): killed for memory, an ANR, force-stopped, a native crash. Each
  session writes the recent ones into its log (`AppExitReasons`), since a
  call's service killed in the background looks like a crash to whoever it
  happened to.

The same start logs each GPU with its driver: from DXGI on Windows (with
NVIDIA's own version number), from sysfs on Linux, from Metal on macOS (the
chip's name and its working set, seen on an M2 Mac mini Dec 1 2026).

**What is in it is what a log line says**, and the log is something people
send. So a line never carries a secret or anything from a sealed message — a
link preview's failure names only the host. As a safety net, every line
passes through `redact` before it is written: anything shaped like a JWT, the
word after `Bearer`, and the value of `access_token`, `apikey`, `token`,
`password` and the like become `[redacted]`. What it does carry: the version
and system, the GPUs and their drivers, recent crashes and how
Android ended the runs before (library paths and offsets, no memory contents), server and room ids, error text, device
names, and the title of a window being shared.

**What goes to stderr is not this log, and on the desktop libwebrtc puts no
keys there.** On Linux an app started from the desktop has its stderr in the
journal. The libwebrtc flutter_webrtc 1.6.2 downloads (`m150.7871.03`) printed
the frame cryptor's `raw_key` and `derived_key` there in every build, so each
call left its key behind, and nothing outside the library turns that off since
m150. libwebrtc `.04` made release builds silent again, and the desktop builds
take `.07`, which has that change, through flutter_webrtc 1.6.3 (verified with
`.04` Oct 21 2026 and with `.07` Nov 13 2026); the web logs none.
Android printed them to logcat on its separate build
(`io.github.webrtc-sdk:android` `150.7871.01`) with the same default and no way
to change it from outside. 1.6.3 moves it to `150.7871.04`, which prints none
(verified Nov 13 2026 on a phone in an encrypted call: libwebrtc still logs
there, but no key lines). iOS and macOS are not checked.

**Report a bug** (Settings → Help) sends it. The person writes what
happened; `BugReportRepository` files it on central (`submit_bug_report`, ten
a day per account, a Rift account required), then uploads the newest four log
files, gzipped, into `bug-reports/<uid>/<report id>/`. The bucket takes a file
only under the uploader's own report, within an hour of filing it and four
files to a report, so a report id is not somewhere to keep putting bytes. Only
a moderator with a second factor reads them, on `rift-admin`'s Bug reports
page; central deletes a report after 90 days, or sooner when a moderator deletes
it there (`moderation_delete_bug_report`, or several at once with
`moderation_delete_bug_reports`), and the nightly sweep its files. A
report's words, without its logs or who sent it, can also post to the moderators'
private channel (`report_webhook_config`, in `rift-central`'s HOSTING.md).
The dialog says what goes with it before anything is sent. On a desktop,
Help also opens the logs folder, for someone sending them by hand.
