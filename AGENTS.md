# AGENTS.md — Rift coding conventions

Rift is a self-hostable Discord alternative: Flutter (UI, all platforms) + Rust (screen capture
pipeline via flutter_rust_bridge) + Supabase (self-hostable backend: Postgres, Edge Functions,
Storage) + LiveKit (voice/video). Design goals: clean minimal UI, maximum use of space (every
piece of chrome can collapse/hide), fast native screensharing.

These conventions are extracted from the existing code. Match them; don't introduce parallel
patterns. For the shape of the system and the reasoning behind it, see `ARCHITECTURE.md` — an
overview, so read it before touching vault, auth, backup or messaging code, and follow it to
`WIRE.md` for a format, to `CALLS.md` for how a call or share works underneath, to a
migration for what the server stores, or to `API.md` in `rift-self-host` for an endpoint.
**`CODE_STYLE.md` covers file size budgets, one-widget-per-file, extracting shared logic, and
central constants — read it before adding to an existing file or copying a block of code.**
**`BEST_PRACTICES.md` covers where state lives and how it moves — one source of truth, app vs
widget state, cubits that need each other, state equality — read it before adding a cubit,
a fetch, or state to a widget.**

## Layout

```
lib/
  data/           # No Flutter UI imports here
    classes/      # Plain immutable models
    enums/        # Enums with fromString/toJson helpers
    repositories/ # All external I/O: HTTP, Supabase, crypto, secure storage
    apis/         # One feature's calls to a server (SoundboardApi): which server,
                  # its token and re-login through SessionRepository, and the
                  # refusals put into words. ServerCubit makes none of them
    constants.dart# `K` class — layout constants (sizes, paddings)
  logic/
    cubits/       # One folder per feature: foo/foo_cubit.dart + foo_state.dart
    services/     # Platform services (sound, Windows sound settings)
    ptt/          # Push-to-talk key and mouse button listener
    visibility/   # Whether anybody can see Rift (AppSeenListener), which pauses watched pictures
                  # and stops animations (TickerMode)
    shortcuts/    # Keys for mute, deafen, leave and clip, from anywhere (CallShortcutListener)
    mic_badge/    # A mic on the Windows taskbar button and tray icon, or the Mac's Dock icon,
                  # while the call hears you (MicBadgeListener; the runner draws it,
                  # mic_badge.cpp, RiftMicBadge.m)
    games/        # Holds RunningGameCubit (the game you are playing, rust/src/games) while
                  # you are in a call, or always while the activity status is on
                  # (GameWatchListener), and hears CS2's Game State
                  # Integration while it runs beside a call (Cs2DeadListener, services/cs2/);
                  # puts DPDFNet-8 back 30 s after a game it gave way to closes
                  # (DpdfnetStepUp)
    helper_methods.dart  # HelperMethods: toasts, navigation, printDebug
  presentation/
    common/       # Shared widgets (AppModal, AppTitleBar, ...)
    routing/      # go_router setup (AppRoutes)
    screens/      # Folder per screen; nested feature folders with widgets/ subfolders
    theme/        # app_palette.dart + palettes/ (themed colors), app_text.dart (type),
                  # app_shadows.dart (depth), custom_colors.dart (status colors)
  src/rust/       # GENERATED flutter_rust_bridge bindings — never edit by hand
rust/src/api/     # Rust API surface exposed to Flutter — bridge functions and types only
rust/src/screenshare/  # What those functions call: session, capture, audio/ per platform
rust/src/games/   # Which game is running: Steam games by library folder (steamlocate), other
                  # launchers' by the folders they record (Epic, GOG, Battle.net, Ubisoft, EA,
                  # Riot, Rockstar, Amazon, Heroic, Steam shortcuts), the Xbox app's by folder,
                  # a few from a short list; processes from sysinfo; CS2's cfg folder (cs2.rs)
third_party/      # Code kept here: packages to patch, and RNNoise — each says why in its RIFT_PATCHES.md
                  # (LiveKit's Rust SDKs are patched in a fork instead, pinned in rust/Cargo.toml)
native/noise_filter/  # C++ the Linux and Windows runners link in (on the Mac the Rust
                      # library builds it in, on flutter_webrtc's AudioManager:
                      # rust/build.rs, *_mac.mm): a noise model inside
                      # libwebrtc's processing of the mic — RNNoise (its weights
                      # downloaded the first time it is put on), or DPDFNet
                      # (rust/src/dpdfnet, on Ceva's own runtime for it, which
                      # native/dpdfnet builds for Linux and Windows, or on ONNX Runtime,
                      # which a computer Ceva's cannot run on downloads) from the Rust
                      # library — then the mic volume, with a limiter,
                      # all switched from Dart over FFI (NoiseFilter, MicVolume). The
                      # settings mic test reads the mic outside libwebrtc and runs the
                      # same steps in rust/src/mic_test/clean.rs, borrowing the runner's
                      # RNNoise, so it sounds like the call
native/call_clip/     # C++ linked in with it: a tap on what the call plays (libwebrtc's
                      # render pre-processing), and the mic from the noise filter, kept
                      # in a ring while clipping is on; Dart reads it over FFI
                      # (lib/logic/services/call_clip/, CALLS.md *Clipping a call*),
                      # and rust/src/call_clip encodes the soundboard's MP3 (LAME)
```

## State management — Bloc/Cubit only

- One cubit per feature under `lib/logic/cubits/<feature>/`. No Provider, Riverpod, setState-based
  app state, or singletons for shared state.
- **Persisted state** → `HydratedCubit<State>`; **ephemeral state** → plain `Cubit<State>`.
  Every hydrated cubit overrides `storagePrefix` with a name from `HydratedKeys`
  (`logic/services/hydrated_keys.dart`). The default is the class name as the
  build sees it, which in the obfuscated Windows installer and minified web build
  is a scrambled name that changes every release. An update then finds nothing
  saved, and the servers and settings start over. A new one also needs its shape
  in `HydratedKeyRecovery.kindOf`.
- State classes live in a `part` file (`foo_state.dart`, `part of 'foo_cubit.dart';`). They are
  immutable, with `const` constructors where possible, a `copyWith`, value equality
  (`Equatable`, every field in `props` — `BEST_PRACTICES.md` §4), and for hydrated cubits
  `@JsonSerializable` + generated `_$FooStateFromJson/ToJson` (run
  `dart run build_runner build` after changing them — `.g.dart` files are committed).
- Transient fields inside a hydrated state are excluded with
  `@JsonKey(includeFromJson: false, includeToJson: false)` and grouped under a
  `// ── Transient ──` banner, persisted fields under `// ── Persisted ──`.
- Clearing a nullable field goes through an explicit flag param in `copyWith`
  (e.g. `copyWith(clearPushToTalkKeybind: true)`), never `null`-means-clear.
- **Large cubits are split into `part` files with private mixins**: `server_cubit.dart` +
  `server_crud.dart` / `server_selection.dart` / `server_details.dart`, each defining
  `mixin _ServerCrudMixin on Cubit<ServerState>` with abstract getters for shared dependencies.
  Follow this pattern instead of letting a cubit file grow past a few hundred lines.
- Existing cubits take others through their constructors, or after construction through
  an explicit setter (`injectNotifications(...)`) where construction would be circular — never
  via service locators. Don't add new ones: share a repository stream or bridge with a
  `BlocListener` (`BEST_PRACTICES.md` §3).
- Cubits never do I/O directly; they call repositories (`ServerRepository`, `CryptoRepository`,
  `SecureStorageRepository`, ...). Repositories never emit state.

## Data layer

- Models in `data/classes/` are plain Dart: final fields, `const` constructor, `Equatable`
  props over every field, hand-written
  `fromJson`/`toJson` with **snake_case JSON keys matching the server** (`channel_type`).
  `@JsonSerializable` codegen is used for cubit states, not for these API models.
- Multi-value returns use records:
  `Future<({bool success, String? content, String? error})>`.
- All Edge Function calls return the shared `APIResponse` (mirrors the
  `{success, data, error, code}` envelope). Check `response.success`; never assume HTTP errors —
  the API always returns 200.
- Session (JWT) expiry is handled centrally by `SessionRepository` (a silent SIWS re-login,
  signed with the seed from secure storage); new API calls must go through it rather than
  re-implementing refresh/retry: `callFor(server, …)`. A feature's calls live in its own
  class in `data/apis/`, **bound to one server**: it takes a `ServerSession`
  (`SessionRepository.on(serverId)`), whose `call` signs in again and retries, and none of
  its methods takes a `serverId` or falls back on the selected server — that fallback is how
  a call kept running on one server sent its work to the server being read, and how a
  dialog about one server wrote to another (`test/server_binding_test.dart` fails on it).
  The calls made before there is a server — creating one, reading an invite — are
  `JoiningApi`'s. The class holds nothing, so a cubit builds one for the server it is about
  and a widget builds one from `ServerScope.read(context)`. A write other members must see at
  once is followed by the caller ringing `ServerEventsCubit.notifyServerChanged`, since the
  class cannot reach a cubit. `ServerCubit` publishes its server list into the repository on every change and writes back the
  token and details each re-login brings (`SessionRepository.logins`), so neither it nor the
  vault holds the other. A cubit reads the list there too (`servers`, `serverById`, and
  `changes` for when it moves), and joins Realtime topics on `SessionRepository.realtime`;
  only what changes the list itself takes `ServerCubit`. No cubit reads the selection: one
  is told its server — `ServerHub` names the selected one to the open channel and the DM list
  (`showServer`), `openChannel` and `startCall` take theirs — and keeps it, so work begun on
  one server ends there however quickly the selection moves on
  (`test/server_binding_test.dart` fails on a read anywhere but the hub).
  A write that moves something the list holds — a role change moves
  your own permissions — ends with `SessionRepository.refreshDetails`, and the cubit lands
  the re-read from `SessionRepository.details` before the call answers.
- A call to central (the account, Rift DMs, the directories, cloud backup) returns its failure through
  `CentralFailure.response`, and a typed catch (`on PostgrestException`) asks
  `CentralFailure.isUnreachable` first. Each Supabase client reports central being down its own way,
  and shown as it came a new user's first sign-in failed with a socket error.
- Enums carry their own `fromString` / `toJson` conversions (see `channel_type.dart`).
- **A picture from storage has one copy, in `MediaStore`, and widgets draw it from
  `MediaCubit`.** A widget asks with `want` and selects its own entry (`StoredPicture`,
  `UserAvatar`, `ServerIcon`, `AttachmentImageThumb`); the code that fetches or uploads
  writes the store. Never hold fetched bytes in a widget: a failure there sticks, and nothing else hears when
  the picture lands (`BEST_PRACTICES.md` §2). `MediaStore.images` holds each avatar and icon
  under the host it came from as well as its path (`MediaStore.keyOf`), in memory and on disk
  between runs (`MediaDiskCache`), since a server chooses its own paths and could repeat
  another's. So whatever loads or puts one passes its `origin`, and whatever draws one hands
  `StoredPicture` the same host (without one, nothing is drawn or saved).
  Attachments never go to disk: they are decrypted message content. A chat
  sound on Linux plays from a memory-backed copy that is deleted after
  (`ChatAudioSource`); nothing else may write one out. On the Mac the audio
  player would write one to the temporary folder, so a chat sound plays
  through the chat video player there, from memory (`ChatSoundPlayer`). A chat video plays from memory
  (`ChatClip`).
- **A conversation's saved copy is fed by the code that fetches its rows.** Each
  chat cubit holds a `SavedConversation`. A new path that brings rows in at the
  live end calls `merge`; one that learns a row changed or went away calls
  `update` or `remove`; an acknowledged send calls `noteSent`. Forget one and the
  next open draws a stale page for a moment, which is exactly the defect nobody
  sees in a test. One that is not open is brought up to date by `SavedCopyRefresh`
  when a message rings for it. The copy is a head start that the fresh page *replaces*.
  Never merge it into live state (`ARCHITECTURE.md` §4, *Saved on the device*).
  Message search is fed beside it: each cubit's `_decryptRows` hands what it
  returned to `SearchFeed.messages` (opened and locked rows, never a dropped
  one), and every place that hears of a delete calls `SearchFeed.removed`.
  Only rows just fetched are fed. A saved copy opens through `_openRows`,
  which feeds nothing: it can still hold a message deleted while the
  conversation was closed, and feeding it put that message back into search
  (`test/search_saved_copy_guard_test.dart`).
  What a row becomes is `ChannelRows` or `DmRows`, which `SearchCatchUp` (edits
  made while the app was closed) and `SearchBackfill` (the background download)
  call too: a new way of opening rows goes there, never beside it, or search and
  the chat can disagree about a forgery. A path that learns of new rows it does
  not open itself (`SavedCopyRefresh`, and every channel message that rings for
  a channel not open, whatever its notification level) calls `SearchFeed.arrived`,
  and one that gains a key calls `SearchFeed.keysArrived`, so the download reads
  them after a random wait of up to 30 seconds (`arrivedSpread`), and at most
  once per conversation every two minutes (`arrivedEvery`).

## Crypto rules

- Every cryptographic operation lives in `CryptoRepository` — never inline crypto in cubits or
  widgets. Argon2id derivation runs in `Isolate.run` to keep the UI thread free; keep any new
  heavy crypto off the main isolate the same way.
- Secrets at rest go through `SecureStorageRepository` (flutter_secure_storage), never
  HydratedBloc/JSON state. The one exception is `MessageCache`: a channel's saved
  copy holds its keys, in a file sealed under a key derived from the seed. It is
  therefore no more exposed than the seed in secure storage. Keep it that way:
  nothing goes in that file unsealed. Call clips (`ClipLibrary`) are kept the same
  way, under a key of their own: decrypted call or message content never goes to
  disk unsealed unless the person saves it themselves.
- Anything touching vault export/import must keep backward compatibility with existing
  `BackupFile.version` values.

## Presentation

- **"Cannot read it" and "must not show it" are different, and must never share a branch.**
  A message sealed under a key this device lacks is *locked* — render a placeholder with its
  author and time, because nothing is wrong and it opens when the key arrives. A message whose
  signature fails is *dropped*, silently and completely, because a placeholder there would let a
  forger prove a message existed. Collapsing the two is what made a channel with no key look
  empty. Same rule for any surface that decrypts: `ARCHITECTURE.md` §4, *Three things a client can
  do with a row*.
- **An unencrypted message is badged, always.** Webhooks (and later bot commands) write bodies the
  server can read, in channels where everything else is sealed. `MessageOriginBadge` says so and
  has no off switch — and the *grouping* rule has to agree, or a badge-less row tucks under a
  badged one. Group by `ChatMessage.groupKey`, never by `authorId`. The one exception is a member's
  message in a channel whose encryption was turned off (`Channel.isEncrypted`,
  `ChatMessage.inPlainChannel`): there every new message is in the clear, so the header's
  "Not encrypted" chip and the composer's notice say it once instead. Webhooks stay badged there.
- **Keep widget files small — one widget per file wherever possible.** A component gets its own
  folder containing its main file plus one file per helper widget (e.g.
  `invites/invite_modal.dart` + `invites/widgets/invite_form.dart`). Helper widgets that are
  genuinely a few lines may stay private (`_Foo`) in the same file, but a file approaching a few
  hundred lines with multiple widget classes must be split into a folder. Refactor files toward
  this shape whenever you touch them.
- **Colors:** never hard-code a `Color` in a widget. Themed values live in
  `theme/palettes/*.dart` (one `AppPalette` per file, `dark` + `light`), surfaced through a
  semantic getter on `ThemeState` (`bgSecondary`, `textTertiary`, `channelActiveBg`, ...).
  Widgets read it with `context.theme` (`theme/theme_context.dart`) — `ThemeState` is a
  `ThemeExtension` installed on every `ThemeData` — never as a constructor parameter threaded
  down from whoever built the widget. To add a color: add the field to
  `PaletteColors`, give all four palettes both modes, add one getter — no
  `isDarkTheme ? ... : ...` branching inside widgets. Status colors (success/warning/error,
  online-green) stay in `CustomColors`, are shared across palettes, and must never be
  repurposed as accents.
  What is drawn over video, photos or the app-wide scrim reads `MediaColors`
  (`theme/media_colors.dart`): the picture underneath is dark whatever the theme. Text on an
  accent fill is `onPrimary` — not white, which is dark on some palettes — and on the red
  error fill `CustomColors.onError`.
- **The surface ladder is the layout language, and its order is load-bearing:** `bgPrimary` is
  the *canvas* the floating panels sit on and is never a content background; `bgContent` carries
  content panels (chat, stage, settings body); `bgSecondary` carries chrome panels (sidebar,
  members); `bgTertiary` is inset (fields, composer); `bgElevated` floats above everything
  (dialogs, menus, popovers). `test/app_palette_test.dart` fails if a palette breaks the
  ordering or drops body text below WCAG AA on the content panel.
- **Type:** `AppText` (`theme/app_text.dart`) holds the scale: eight sizes, 9 / 11 / 12 / 13 /
  14 / 15 / 18 / 21 (9 for the member list's role pills alone), and every style is one of them. A call site never sets a size —
  `copyWith(fontSize:)` is banned; a place that needs a size needs a token. In a phone-width
  window `PhoneTextScale` sets the whole scale a step larger (body 15) through the text scaler,
  so the tokens keep their ratios and nothing needs a phone size of its own. Styles carry size,
  weight, spacing and family but never colour — finish one with
  `.copyWith(color: theme.textSecondary)`. Geist for UI; `figure`/`kbd`/`code`/`mnemonic` are
  mono, reserved for figures that line up or tick in place, keyboard chips and strings copied
  exactly. Timestamps (`meta`) are sans with tabular figures, and a time of day is
  twelve-hour with AM or PM, always through `formatClock` (`logic/services/clock_time.dart`).
- **Radius:** three steps in `K` — `radiusRow` (8, anything pressed), `radiusCard` (12,
  cards, menus, panels and dialogs), `radiusPill`. No literal radii in widgets.
- **Selection:** one language everywhere — a flat `channelActiveBg` tint and a 1px
  `channelActiveBorder`, the same width as the resting hairline (`SelectableSurface`, `NavRow`,
  the voice card). No gradients, no glow: primary buttons and the send control are solid accent.
- **Motion:** durations are `AppMotion` tokens (`react`, `state`, `enter`), never literals.
- **Depth:** elevated chrome reads its shadow from `AppShadows`, never a hand-rolled `BoxShadow`.
- **A field's tap target is the box it looks like, not the strip of text inside it.** A bare
  `TextField` only hit-tests its own decoration, so one drawn inside a taller bar — the
  composer, a search pill with a magnifier beside it — leaves the padding, the icon and the
  gaps between controls inert, and the only way to get a caret is to aim at the placeholder.
  Wrap the painted box in `TapToFocus` (`presentation/common/tap_to_focus.dart`); buttons
  inside keep their own taps and cursors. `AppTextField` needs nothing — Material's own
  decoration is the target — but its label is wrapped, so clicking the label focuses the
  field. `test/field_hit_area_test.dart` taps the corners of each bar on every platform.
- **Motion has a vocabulary — use it, don't invent a duration.** `AppMotion` (`theme/`)
  names three lengths by job: `react` for a control answering the pointer, `state` for one
  changing under your hand, `enter` for something arriving that the user did not do. The
  rule they encode: **nothing the user is waiting on runs longer than `state`.** Two things
  moving over the same duration on different curves still read as two animations, so take
  the curve from there too (`settle`, `arrive`, `pop`, `panel`). Panel travel times stay in
  `K`, beside the geometry they move.
- **Anything that loops, or follows a stream of reports, steps rather than animates.** An
  animation draws a frame on every vsync, 165 a second on a 165 Hz laptop, and each frame
  redraws the whole window. That is fine for a 140ms answer to a click and costly for
  anything that runs for minutes. So `LoadingDots` and the sound share's bars step about
  fifteen times a second on a `Timer`, painted from a `ValueNotifier` inside a
  `RepaintBoundary`, as `SpeakingRing` steps its fade. They stop when `TickerMode` is off,
  since a `Timer` does not hear it by itself. `ProgressTrack` and `DownloadRing` jump to each
  report: a slide toward every report kept one animation running for a whole download. On
  screen the dots cost 16.9% of a core animated and 4.2% stepped (Nov 15, Linux). While
  nobody can see Rift, `AppSeenListener`'s `TickerMode` stops every animation.
- **An arrival animates once, and only for what actually arrived.** Anything that animates
  on first build animates a whole backlog the moment a list is reopened — so the list primes
  (`ChatMessageList._seen`, `MessageReactionsBar._shown`) and only what turns up afterwards
  moves. Prime in `initState`, never a `late` field: a `late` initialiser runs on first
  *access*, which is the first `didUpdateWidget`, by which point `widget` already holds the
  new list and the priming swallows the arrival it exists to let through. The animating
  widget then captures the answer in its own `initState` and stops asking, or the next
  rebuild tears the animation out mid-flight.
- **Animate what changed, not what happens to be on the same widget.** An `AnimatedContainer`
  animates *every* property it is given — handed a padding that is really a layout mode, a
  window crossing the breakpoint gets the wrong density for 140ms (`NavRow` keeps its padding
  in a plain `Padding` inside). And `AnimatedDefaultTextStyle` *replaces* the ambient style
  rather than merging, unlike `Text(style:)` — merge explicitly or `AppText`'s inherited
  metrics quietly go missing.
- **An `InkWell` inside a box that paints its own background needs a `Material` inside that
  box.** Ink is drawn on the nearest `Material` *above* the well, so a highlight under an
  opaque fill is painted and then covered — the button works, nothing lights up, and the tap
  target is invisible until you click it. `PopoverSurface` puts its `Material` inside its
  fill for this reason, and `ComposerIconButton` carries one. A control whose *child* is
  opaque (a gradient, an avatar) can't be fixed this way at all and must lift itself —
  see `ComposerSendButton`. `test/hover_feedback_test.dart` renders the pixels with the
  pointer on and off, because this is a bug you cannot see by reading the widget tree.
- **Anything clickable shows the hand cursor.** Flutter 3.41 switched buttons and `InkWell` to
  the plain arrow on desktop (the web kept the hand). The Material buttons get it back from
  `app_theme.dart`; `InkWell` has no theme, so every one passes
  `mouseCursor: WidgetStateMouseCursor.clickable` as its first argument (it still shows the arrow
  while disabled), and a bare `GestureDetector` tap sits in a
  `MouseRegion(cursor: SystemMouseCursors.click)`. `test/clickable_cursor_test.dart` fails on an
  `InkWell` that forgets.
- **Every text field gets the app's right-click menu.** Flutter's own lists only what applies
  at that moment, so an empty field with no text on the clipboard opened nothing at all. A raw
  `TextField` or `SelectableText` passes `contextMenuBuilder: TextFieldContextMenu.builder` as
  its first argument (`AppTextField` already does), or `TextFieldContextMenu.pasting(...)` where
  Paste can attach more than text, as in the composer. `test/text_field_menu_test.dart` fails on
  one that forgets.
- **Shared UI to reuse before hand-rolling:** `AppPanel` (a floating panel), `CanvasBackdrop`
  (the lit ground), `NavRow` (any navigable sidebar row),
  `NavButton` (a sidebar button to a place, with a line under its name: a server's Inbox,
  Rift DMs' Friends), `SquircleAvatar` (the
  initial alone: it takes no picture) / `UserAvatar` (a person's picture, by its storage path)
  / `ServerIcon` (a server's picture),
  `RoundedPicture` (an avatar or icon picture, its corners cut into its pixels and drawn as a
  plain square: on an AMD PC under Linux a clipped one, `DecorationImage` included, flickered
  square, and a rounded picture fill came out stepped),
  `choosePicture` (pick a picture and crop it square for an avatar or icon — never
  `pickPicture` alone, which only shrinks and checks it),
  `ViewablePicture` (a profile's picture that opens full size in `showImageViewer`),
  `SpeakingRing`, `StatusChip`, `ContextMenuPanel` + `ContextMenuItem`, `TapToFocus`,
  `SharedBackdrop` (round the frosted glass over one picture, each piece a
  `BackdropFilter.grouped`, so they blur one copy of it; what paints later gets its own),
  `AppDropdown` (a choice from a list — never Material's `DropdownButton`),
  `SearchPill` (a search box: magnifier, text, clear cross) or `SearchTextField` (its text alone,
  for a search that is a row of a panel) — never a bare `TextField` beside a magnifier, which takes
  no size from the theme (`test/search_field_size_test.dart`),
  `RisingPanel` (a volume's track standing up over its speaker on hover, drawn in the overlay —
  never a track sliding out sideways, which pushes the controls beside it), `ViewerActions` (Save
  and Close on a dark pill, over a picture or video opened in the window). Avatar gradients come
  from `IdentityGradients` and are deliberately *not* palette-derived, so a person looks the
  same to everyone in a channel whatever theme each is running.
- Layout constants (widths, heights, paddings, radii reused across files) go in `K`
  (`data/constants.dart`), not magic numbers.
- Dialogs use `showCustomDialog` / `AppModal` from `presentation/common/`; pass existing cubits
  in with `MultiBlocProvider` + `BlocProvider.value` (never construct a new cubit for a dialog).
- **What the app keeps live about a server is that server's `ServerContext`**
  (`logic/services/`): its roster, presence, soundboard, voice listeners, reports, doorbell and the call's bot players,
  each cubit bound to that one server. `ServerHub` keeps one per server something holds — it
  holds every server on the list itself, so switching servers reads a roster and presence
  already there, and the call's and a page's (`ServerContextScope`) hold theirs too — and
  shuts a context down the moment the last hold goes, which is when a server is left. None of these cubits follows the selection: a second copy for the call, or a
  pinned one for a dialog, is what this replaced. With nothing selected, `ServerHub.none` is
  provided instead — the same cubits, empty — since the channel list and the call's pane are
  drawn either way. A new per-server cubit goes in the context.
- **A widget learns its server from `ServerScope`, never from the selection.** It builds its
  `data/apis` class from `ServerScope.of(context)` (`read` in a callback) and asks
  `ServerState.serverOn`, `meOn` or `permissionsOn(ServerScope.idOf(context))` about it —
  hoisted out of a `select`, which runs again outside the build. Ask in a `select`, never in
  a `BlocBuilder`'s `buildWhen`: a builder keeps the last state its filter let through, so a
  filter holding the old id kept out the change that added and selected a server, and the
  header and dock looked the new one up in a list from before it existed
  (`test/scope_follows_new_server_test.dart`). None of them falls back on
  the selected server; only what chooses, marks or switches the selection reads it, and the
  guard test lists those. A dialog that moves the selection while it is open — joining a
  server from Add server — still carries the scope it opened in, so what it asks about the
  new server it names by id.
  `SelectedServerScope`, round the navigator, makes the selected server the default for every
  page, dialog and menu; what is about another server provides its own over it. Manage server
  does, for the server it opened on, and so does the call (`CallServerScope`, round the grid and
  the soundboard button), which stays on screen while another server is read. Each of these is
  a `ServerContextScope`, which provides that server's context's cubits below the scope, so the
  roster or soundboard a widget reads is its server's. What a
  widget opens outside its tree takes the scope along: `showCustomDialog`,
  `showDialogFromMenu`, `showAppSheet`, `showAnchoredPanel` and the context menu do it themselves
  (`ServerScope.carry`, holding the context while open), which is why a dialog opens through them and not a bare
  `showDialog` — that one opens on the selected server, whatever it was opened from.
- Toasts/errors go through `HelperMethods.showToast` / `showError` (toastification) — no
  SnackBars — called from the presentation layer, not from a cubit: a cubit sets a `Notice`
  in its state and `NoticeListeners` shows it (`CODE_STYLE.md` §8). A toast is closed with
  `dismissToast`, never `toastification.dismiss`: toastification lists a toast only after
  the next frame, so one closed before Rift drew it stayed up for good. Logging through `HelperMethods.printDebug`, not bare `print` (Dart side): its lines go to the app's log in every build, which people send with a bug report, so never log a secret or anything from a message (`ARCHITECTURE.md` §9).
- `buildWhen` / `listenWhen` are used on hot-path builders to limit rebuilds (see
  `home_screen.dart`); do the same for anything rebuilding inside the call screen.
  A chat screen rebuilds per upload tick, keystroke and arrival, so each part of it
  watches only its own slice of state (`ChannelChatView`), and `ChatMessageList` hands
  back a row unchanged while its inputs are (`_MessageListRowsMixin`). A new
  `ChatMessageRow` parameter goes into those inputs, or kept rows draw its old value;
  `test/message_list_rebuild_test.dart` counts the rows a change rebuilds.
  In a call, who is speaking flips several times a second per talker, and only the
  ring round the speaker shows it. A speaking-only change emits no `LiveKitState`
  (`_syncParticipants(speakingOnly:)`); it reaches the UI in `AppState.participants`,
  which each ring selects for itself, and anything drawing the rest of a person
  compares with `sameApartFromSpeaking`. `SpeakingRing` sits between repaint
  boundaries, so its short fade repaints only itself, and holds still while someone
  talks: a ring that breathed redrew the whole window sixty times a second for as long
  as anyone spoke, minimised or behind a game too (`test/speaking_ring_test.dart`). Its
  fade is three steps on a timer, not an animation: each frame still costs the whole
  window, and a 140 ms animation was 23 frames at every pause in speech on a 165 Hz
  screen. Anything that changes as often as speech does steps the same way. A
  call's length ticks in its own `CallClock`, never by `setState` on the widget around
  it, and in whole minutes: one a second redrew the window every second of every call. A list beside the call keeps its rows the same way as the chat: each rail chip
  selects its own unread count, and `MembersSidebarList` keeps unchanged rows.
  `test/call_rebuild_test.dart` and `test/members_list_rebuild_test.dart` count them.
- **Remote audio in a call is held, never unsubscribed** — deafened, an unwatched stream,
  a share whose owner left. `_AudioReceptionMixin` decides it in one place
  (`hearsRemoteAudio`) and uses `disable()`/`enable()`. A track subscribed again after an
  unsubscribe gets a second receiver with the first one's id, and its frame cryptor lands
  on the wrong one: static until rejoin (`CALLS.md`, *Receiving a call's
  audio*). A stream's picture is held the same way (`_PicturePauseMixin`). Only your own share may be unsubscribed;
  `test/audio_reception_test.dart` fails on any other `unsubscribe()` in the call.
- **On Windows, Dart runs on the window's thread**, Flutter's default
  (`windows/runner/main.cpp`). From Oct 2026 to Nov 2026 it had a thread of its own, when
  the engine's timer woke the main thread a thousand times a second; Flutter 3.50 no longer
  does, and a watched share costs the same either way (`CALLS.md` *Rift beside a game*).
  So the desktop window is driven directly over FFI (`AppWindow`, window_manager's native
  API), and that call is synchronous: a resize, move, show or full screen answers at once,
  re-entering Dart with the new size and a whole frame of its own. **Never call one from
  build, layout, `initState`, `didChangeDependencies` or `dispose`** — wait one event first,
  as `WindowFullscreen.set` does. From inside a frame it left full screen black on Windows
  and froze a debug build. `AppWindow.events` can fire from inside such a call too.
  The tray icon on Windows stays the runner's (`tray_icon.cpp`, `WindowsTray`): it came in
  when tray_manager's, made from Dart's own thread, stopped answering clicks from beta.5 to
  beta.10, and a runner-owned icon works whichever thread Dart is on.
  Flutter never recovers from a GPU reset: a game that crashes the driver takes Flutter's
  device with it, and the engine keeps drawing on the dead one, so the window stays white
  while the call goes on. The runner watches a device of its own on Flutter's adapter
  (`gpu_watch.cpp`) and Dart restarts Rift into the call (`GpuResetListener`, `relaunch.cpp`).
  The runner sets the noise filter up in `FlutterWindow::OnCreate`, and Dart may ask before
  it is there, so `NoiseFilter` waits for it (`ready`) and settings say so
  (`NoiseFilterWork`) rather than reading its absence as for good, which once left Windows
  with no models and no mic volume.
  Dart does not hear the window minimised or hidden: the app lifecycle reports only the
  focus there, so whether anybody can see Rift comes from the runner (`rift/window_seen`,
  `AppSeenListener`; the Linux runner answers it too, under Wayland, where GTK 3 never
  hears minimised, and the Mac runner from the window's occlusion state), and a watched
  stream's picture is off while nobody can (`CALLS.md`, *Watching while Rift cannot be
  seen*).
- Platform gating: `kIsWeb` for web, `Platform.isX` for desktop specifics. The Rust bridge is
  desktop/mobile only (`if (!kIsWeb) await RustLib.init()`); web must degrade gracefully.
- Navigation is go_router via `AppRoutes`; use `HelperMethods.pushOrGoToRoute` when a route must
  behave differently on web.

## Style

- Section banners use box-drawing comments, matching existing files:
  `// ── Section name ──────────────────────────`
- `///` doc comments on public members explain *why* / non-obvious constraints, not what the
  code visibly does.
- Files snake_case; classes UpperCamelCase; private mixins/widgets `_`-prefixed.
- Relative imports inside `lib/` (`../../../data/...`), ordered: `dart:` → `package:flutter` →
  other packages → relative. No `package:rift/...` self-imports. Material's widgets come from
  `package:material_ui/material_ui.dart` (they left the SDK in Flutter 3.50, and its
  `package:flutter/material.dart` is deprecated), sorted with the other packages; `dart fix`
  moves a stray old import.
- Lints: `flutter_lints` defaults (`analysis_options.yaml`). `flutter analyze` must be clean
  before committing.

## Rust side (`rust/`)

- `rust/src/api/` is *only* the bridge: each function Dart can call exists there exactly once,
  on every platform, and dispatches into `rust/src/screenshare/`. The codegen scans `api/`, so
  nothing internal may be `pub` there — internals are `pub(crate)` and live outside it.
- `cfg(desktop)` (emitted by `rust/build.rs` for Windows/Linux/macOS) gates everything that
  touches LiveKit; per-OS code sits in its own file (`audio/linux.rs`, `audio/windows.rs`,
  `thumbnail.rs`) gated at the `mod` line, not item by item. Shared code
  that calls into one gates that one statement (`#[cfg(target_os = "windows")]
  paths.extend(windows::image_path(pid));` in `games/mod.rs`), never a copy of
  the function around it.
- Functions crossing the bridge return `Result<T, String>` — errors are plain strings for Dart.
- Log with `log::` (`info!`/`warn!`), never `println!`: `init_app` installs a logger on every
  platform and stdout goes nowhere in a Windows release build. On Linux and Windows the same
  lines go to the app's log file (`logging.rs`), which people send, so no secrets in them.
- Pure logic (frame sizing, pixel sampling, sample conversion) is a plain function with unit
  tests; `cargo test --release` runs them anywhere. `cargo test live_ -- --ignored --test-threads=1` runs a real share
  against a LiveKit server (see `rust/src/screenshare/live_test.rs`). DPDFNet's tests need
  a runtime, and neither is part of the crate: `RIFT_DPDFNET_LIB=<rift_dpdfnet.dll>` for
  Ceva's, with `RIFT_DPDFNET_WEIGHTS=<OUT_DIR/source/models>` for its weights
  (`native/dpdfnet/test.sh OUT_DIR` builds one, and runs Ceva's own tests on it),
  `RIFT_ONNXRUNTIME=<libonnxruntime.so>` for ONNX Runtime (from Microsoft's release archive,
  or the copy the app downloaded; the ONNX models are read from `rust/models`), and both for the test that holds one against the other:
  `cargo test --release dpdfnet -- --ignored`.
- `rust/src/frb_generated.rs` and `lib/src/rust/` are generated. After changing the API surface,
  regenerate with flutter_rust_bridge codegen (config in `flutter_rust_bridge.yaml`,
  pinned to flutter_rust_bridge 2.13.0 — keep the Dart package and codegen versions in lockstep).
- After changing Rust dependencies, run `scripts/generate_licenses.sh`: it rewrites the notices
  for every shipped crate and the prebuilt WebRTC in `assets/licenses/`, and fails if a
  dependency brings in a licence `rust/about.toml` does not accept.
- Local native builds: `./build_rust_local.sh` / `build_rust_local.bat`. CI runs on the GitHub
  mirror, since Actions are off on the Forgejo server until a runner exists: `release.yml`
  builds the Windows installer, the Linux AppImage and archive, the update packages
  and the Android APK and app bundle (signed afterwards by `scripts/sign_release.sh`)
  from a version tag (`RELEASING.md`),
  and `main.yml` precompiles cargokit binaries on pushes to `production`, a branch
  this repository does not have yet.

## Backend

- **The schema is not in this repository.** A server's lives in `rift-self-host/migrations`
  and the shared tier's in `rift-central/migrations`. Each is a small set of files split by
  *kind* — tables, helpers, RPCs, triggers, realtime, storage, jobs, security. Those files
  are the **baseline**, and since Oct 3 2026, when central went to production, they are
  locked: **a schema change is a new numbered file, never an edit to one that exists.** A
  database runs each file once and records its checksum (central's `up.sh`, the console's
  ledger), so an edit reaches no database that already ran the file and stops the next
  deploy. `migrations/locked.sha256` holds every file's checksum; add a new file's line in
  the commit that adds it, and `./scripts/check_locked.sh` (run by `db_test.sh`) fails on
  an edit or a missing line. Write a new file to apply cleanly on top of the last one, and
  say why in its header — what it changes and what for — since the baseline no longer
  states the whole shape. The baseline's security file comes after everything *it* creates:
  Supabase grants `anon` EXECUTE on every new function in `public` by default, and only an
  explicit revoke takes that back. So a new file revokes from `PUBLIC, anon, authenticated`
  and grants by name whatever it adds, and the suite's "nothing reachable that nobody
  granted" check fails if it forgets. Run `./scripts/db_test.sh` in the repository you
  touched.
- **The two central directories are not governed alike, and the difference is the
  rule.** A server listing reserves `(supabase_url, server_id)`, the address
  compared by `server_url_key` so that no re-spelling makes a second one — a pair that exists
  whether or not its owner claimed it — so the first publisher locks the real admin out,
  and `publish_server` is service-role only behind an edge function that redeems a
  one-time token against the server's own domain. A bot listing reserves nothing and
  names no database, so `publish_bot` is granted to `authenticated` and uniqueness is
  per account. Before adding a "verify this listing" step to either, ask what there is
  to verify; before dropping one, ask what gets squatted.
- Edge Function changes: keep the `{success, data, error}` 200-always envelope, enforce
  permissions server-side (`is_server_admin` / `is_channel_manager` / `can_create_tokens`,
  delegation rule: you can only grant what you hold), and update `API.md` in
  `rift-self-host`.

## Git

- Commit locally early and often — one logical change per commit (a cubit refactor, a widget,
  a migration), not end-of-session mega-commits. Imperative subject line ("Add channel presence
  rows to sidebar"), body only when the why isn't obvious.
- `flutter analyze` must pass before every commit.
- Never commit generated-file changes (`*.g.dart`, `lib/src/rust/`, `frb_generated.rs`) separately
  from the source change that produced them.

## Keeping the docs true

Docs drift one small change at a time, so they are kept true the same way: **the doc
changes in the commit that makes it wrong**, not in a clean-up later. This holds in every
Rift repository — the siblings have no AGENTS.md of their own, so this is the rule there too.

| When you change… | …update |
|---|---|
| the shape of the system, a trust boundary, or who can see what | `ARCHITECTURE.md` (and its threat table) |
| an endpoint, an RPC's inputs or a refusal code | `API.md` in `rift-self-host` |
| a byte format another implementation must match | `WIRE.md`, then regenerate with `tool/gen_wire_vectors.dart`, which writes each bot SDK's copy too |
| what a bot may see, hear or say | `BOTS.md` |
| how calls or shares behave underneath, or a measurement behind it | `CALLS.md` (and a line in `ARCHITECTURE.md` §5 if it changes what a call is) |
| a convention this code follows | this file, or `CODE_STYLE.md` |
| something you verified by driving the real app | its row in `TESTING.md` (and the local `MANUAL_TESTING.md` log) — what was checked, and what was not |
| what a server operator runs or can rely on | `rift-self-host/README.md`, and the docs in `rift-website` |
| the set of repositories | the *Related repositories* table in each README |

Write docs so they do not go stale by themselves:

- **Name the thing, not where it sits.** Cite a table, policy, function or trigger
  (`messages_select`, `refuse_ineligible_keyring`), never a migration file number or a
  line — the files are split by kind and get rewritten in place.
- **No counts that grow** — tests, files, endpoints. Say how to get the number instead.
- **No machine paths** (`/home/…`, `~/dev/…`). Refer to a repository by name.
- **Say when something was proven, and how** ("verified Sep 27 with two clients"),
  so a reader can tell a claim from a hope — and move a "not yet proved" line the day
  it is proved.

Before finishing a change, search the docs for what you renamed, removed or made
untrue (`grep -rn` across the sibling repos), and fix any stale line you notice in a
file you are already editing.

## Commands

```
dart run build_runner build          # regen .g.dart after @JsonSerializable changes
flutter analyze                      # must be clean
flutter run -d <device>              # run
powershell -File scripts/build_windows.ps1  # Windows release build, for scripts/vpk_pack.sh to pack
flutter build linux --release        # Linux build
scripts/package_linux.sh             # Linux release archive, built the way CI builds it
scripts/build_android.sh             # Android APK + app bundle, debug-signed until sign_release.sh
scripts/release.sh 1.0.3             # version, commit and tag a release (1.1.0-beta.1: a pre-release)
scripts/sign_release.sh v1.0.3       # sign its update feeds once published (the key never leaves this machine)
scripts/build_web.sh                 # web build, with the call-encryption worker
```

## Testing

A `test/` suite covers **pure, deterministic logic**:
- **Auth crypto** (`crypto_repository_test.dart`) — server-identity derivation
  (determinism, per-`(host, serverId)` separation), SIWS message signing, encoding.
- **E2E messaging crypto** (`chat_crypto_test.dart`) — chat-identity derivation and
  its domain separation from the auth key, DM-key symmetry, channel-key wrap/unwrap,
  attachment-blob `encryptBytes`/`decryptBytes`, and the signed message envelope, each
  with its negative case (forge, replay across channels, key-version tamper, wrong key).
- **Models / state** (`server_model_test.dart`, `notifications_state_test.dart`,
  `message_model_test.dart`, `message_body_test.dart`, `message_reaction_test.dart`,
  `public_server_test.dart`) — JSON round-trips, token-freshness and unread math, the
  `signedPayload` binding, permission defaults, the structured message body (attachment
  round-trip + legacy plain-text compatibility), reaction parsing + `ChatMessage.copyWith`,
  and the directory row plus the tag rules it mirrors from central's schema.
- **Storage isolation** (`storage_namespace_test.dart`) — `RIFT_PROFILE` namespacing.

- **Layout and interaction invariants** — widget tests, for what regressed before or
  cannot be seen by reading the widget tree: the composer's centre line
  (`chat_composer_alignment_test.dart`), a field's tap target
  (`field_hit_area_test.dart`), ink that actually paints (`hover_feedback_test.dart`),
  the hand cursor (`clickable_cursor_test.dart`). Each pumps only the widget, with an
  in-memory `HydratedBloc` storage, so it stays pure and fast.

Run with `flutter test`; it must pass (alongside `flutter analyze`) before committing.

Keep tests pure and fast: no network, Supabase, platform channels, or a running app.
Good targets are repository *pure functions* (crypto, encoding), cubit `State` classes
(unread math, `copyWith` invariants), model `fromJson`/`toJson`, and a widget's layout
invariant once it has broken. Don't add integration tests, and don't mock the backend,
unless asked — backend behaviour is verified against the local stack (see
`LOCAL_DEV.md`), not with mocks. When you fix a
logic bug in one of these pure areas, add a case that would have caught it.

**The databases have their own suites, and they are not in this repository.**
RLS is security and Dart cannot see it, so each schema tests itself where it
lives: `./scripts/db_test.sh` in `rift-self-host` for a server, and the same
path in `rift-central` for the shared tier. Each test impersonates a user by
setting `request.jwt.claims` and `SET LOCAL ROLE authenticated`, so it exercises
the same path PostgREST takes, and runs in one transaction ending in `ROLLBACK`.
Run the relevant one after touching a migration, and add a case whenever you add
a policy, a grant or a `SECURITY DEFINER` function.

**Live behaviour is recorded in `TESTING.md`.** Realtime delivery, cross-device
key distribution, presence, LiveKit, the Android foreground service and per-width
layout cannot be covered by either suite, so what has actually been driven through the
real UI — and what has *not* — is a status table there, along with how to drive the
Linux, Android and web clients. Read it before assuming something is untested. When you
verify something live, write the pass up in `MANUAL_TESTING.md` (the full dated log,
gitignored and kept on this machine) and update its row in `TESTING.md`.
