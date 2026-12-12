/// Layout numbers shared across files, grouped by the part of the app they
/// shape. A number one file uses stays a named constant in that file instead.
class K {
  // ── Radii ─────────────────────────────────────────────────
  // Three steps. A surface picks the one for what it is, never a value of
  // its own: a fifth radius is how the scale grew to eight.
  /// List rows, buttons, fields, chips, icon buttons — anything you press.
  static const double radiusRow = 8;

  /// Cards, context menus, popovers, attachments, icon badges — and the
  /// floating panels, dialogs and the voice control bar.
  static const double radiusCard = 12;

  /// Fully round — pills, presence dots, colour swatches.
  static const double radiusPill = 999;

  /// Between toasts stacked in the corner. toastification lays them edge to
  /// edge, and its own cards bring their margin; ours have none.
  static const double toastGap = 8;

  /// Not a step of the scale: the rail's server chips are squircles, and a
  /// squircle's radius follows its size (see [avatarRadiusRatio]).
  static const double radiusRailChip = serverRailChipSize * avatarRadiusRatio;

  /// Avatars are squircles rather than circles: radius is this fraction of
  /// the avatar's size.
  static const double avatarRadiusRatio = 0.28;

  /// Your avatar in the sidebar's dock, and the game's icon on the card above
  /// it, which lines up with it.
  static const double avatarDock = 34;

  /// The sidebar's dock, and the game card above it, which lines up with
  /// it: the side margin, the padding inside, and the gap between a row's
  /// avatar or icon and its words.
  static const double dockInset = 10;
  static const double dockPadding = 8;
  static const double dockRowSpacing = 9;

  /// A server's icon in a search result, and on a chip (Settings →
  /// Activity's servers).
  static const double serverIconResult = 22;
  static const double serverIconChip = 16;

  /// The field choosing which servers see what you play.
  static const double playingReachWidth = 220;

  /// The bar across the top of a pane: the chat header and the voice
  /// stage's context strip. One height, so switching panes does not jump
  /// the content under it by the difference.
  static const double paneHeaderHeight = 52;

  /// [paneHeaderHeight] on a phone, where the bar is the top of the screen
  /// and its back button and title are pressed with a thumb. Every phone bar
  /// shares it — Home, a conversation, Settings, the call — so moving between
  /// them does not jump the content under it. 64 is Material 3's top app bar.
  static const double paneHeaderHeightTouch = 64;

  // ── Controls ──────────────────────────────────────────────
  /// A button. The same as [touchTargetMin], so the app has one control
  /// height rather than a mouse one and a finger one — a phone's dialog
  /// footer and onboarding Continue too. They were 56 once, for a thumb,
  /// which made every phone dialog's buttons a size the page behind it never
  /// used, and a button under a field taller than the field.
  static const double controlHeight = touchTargetMin;

  /// Text fields, dropdowns and segmented options.
  static const double fieldHeight = controlHeight;

  /// The ring a button or switch draws while it has keyboard focus. Painted
  /// in `textPrimary`, which stands out on the accent fill as well as on
  /// the quiet one — the accent itself would vanish on a primary button.
  static const double focusRingWidth = 2;

  /// A text field's line box, as a multiple of its font size. Pinned rather
  /// than left to the font, because the field's padding is worked out from it:
  /// with the font's own metrics the box came out a different height on every
  /// face, and a different one again in tests, which draw with a stand-in.
  /// A whole 20px at the 14px input size: a fractional line box is rounded up
  /// when the text is laid out, and the field came out 44.4.
  static const double fieldLineHeight = 20 / 14;

  /// Square icon buttons.
  static const double iconButtonSize = 40;

  /// A control inside something else rather than one standing on a page: a
  /// bot's buttons in a message, the compact Watch on a small tile, a
  /// dialog's close, a voice note's play, the settings back arrow.
  static const double compactControlHeight = 32;

  // ── Icon sizes ────────────────────────────────────────────
  // Five steps. An icon sits beside text or inside a control, and its size
  // follows which: the app had twelve sizes, so neighbouring rows carried
  // glyphs a pixel or two apart. Big decorative icons — an empty state's —
  // stay local constants.
  /// Beside 11px text: a chip's padlock, a meta line's mark.
  static const double iconTiny = 12;

  /// Beside 12–13px text.
  static const double iconInline = 14;

  /// A list row's leading icon, and a menu row's.
  static const double iconRow = 16;

  /// A scrollbar's thumb, and the lane a list leaves clear for it on its
  /// right (`ScrollLane`): the thumb sits in the middle, 3px from the edge.
  static const double scrollThumb = 6;
  static const double scrollLane = 12;

  /// Inside a button.
  static const double iconButton = 18;

  /// The composer's and the call bar's controls.
  static const double iconLarge = 20;

  /// A bare icon button in a strip of them — the dock, the message hover
  /// toolbar, the reply bar's close, the soundboard's mute.
  static const double iconButtonSmall = 28;

  /// The call's controls in the user dock: shorter than the call bar's, and
  /// as wide as the dock shares out between them.
  static const double dockCallButtonHeight = 34;
  static const double dockCallButtonGap = 6;

  /// Between a phone dock's square buttons — mute, deafen, settings — and
  /// the call's controls in the row above, which line up with them.
  static const double dockIconGap = 5;

  // ── Dialog widths ─────────────────────────────────────────
  /// A form dialog whose fields run in one column.
  static const double dialogWidth = 480;

  /// A person's profile. Wide enough for who they are and what you can do
  /// about them to sit side by side and still clear `ModalColumns`' own
  /// arithmetic: two 260 columns, the rule and its gutters, and the modal's
  /// padding. That is what keeps a profile one screen instead of a scroll.
  static const double profileWidth = 640;

  /// A form dialog holding two groups side by side — see `ModalColumns`,
  /// which needs roughly this much before it stops stacking them.
  static const double dialogWidthWide = 760;

  /// Three groups side by side. `ModalColumns` wants 300 a column plus the two
  /// rules between them, so anything under about 1000 stacks instead — which
  /// still happens, correctly, on a narrow window.
  static const double dialogWidthWidest = 1040;

  /// The manage-server dialog, which is wider than [dialogWidthWidest]
  /// because it spends 196 of its width on the nav column before its pages
  /// see any: `ModalColumns` needs 998 for three columns, the nav, its rule
  /// and the page padding take 245, so under about 1243 the widest page
  /// stacks into one long scroll. This is the width at which Overview stops
  /// doing that.
  static const double manageDialogWidth = 1280;

  /// The manage-server dialog's height, as tall as the window allows up to
  /// this. Fixed for a given window rather than sized to the page, because
  /// its pages swap inside one frame and a frame that resized with each page
  /// would make the nav jump.
  static const double manageDialogHeight = 900;

  /// How much of the window's height the manage dialog may take when
  /// [manageDialogHeight] does not fit — a laptop gets a shorter dialog
  /// rather than one running off the screen.
  static const double manageDialogHeightFraction = 0.88;

  /// A channel's settings: the manage dialog's shape, smaller, because every
  /// page in it is one column — a form, a member list, a row of bots.
  static const double channelSettingsWidth = 880;

  /// Fixed like [manageDialogHeight], so switching pages doesn't move the
  /// nav; the window caps it by [manageDialogHeightFraction].
  static const double channelSettingsHeight = 660;

  /// The most a settings page's segmented choice may spread to — Theme,
  /// Sensitive content. A ceiling rather than a width: three segments across a
  /// desktop pane read as a lost control, but a fixed width overflowed a small
  /// phone. The two pages had 380 and 360, so the same control came out two
  /// sizes.
  static const double settingsChoiceWidth = 360;

  /// The column an onboarding step's form keeps to, so every step's fields
  /// line up with the one before it however wide the window is.
  static const double onboardingFormWidth = 360;

  // ── Touch ─────────────────────────────────────────────────
  /// The shortest a row may be where a finger is the pointer.
  ///
  /// Both Material and HIG put the floor around here, and the app's rows sit
  /// well under it: a [NavRow] is about 32px, which is a comfortable mouse
  /// target and a fiddly thumb one. Applied by padding rather than by a fixed
  /// height, so a row that is naturally taller — one with a subtitle — is
  /// left alone rather than squashed to this.
  static const double touchTargetMin = 44;

  /// The slot the floating pane-menu button occupies at the top-left of a
  /// content pane that has no header of its own — the voice area.
  ///
  /// It floats over the content rather than sitting in a row, so anything that
  /// *does* draw across the top has to leave this much clear or it lands
  /// underneath: the button's 10px offset, its 32px box, and a gap after it.
  static const double paneMenuButtonSlot = 48;

  // ── Layout breakpoints ────────────────────────────────────
  /// Where the member list stops being worth 232px of a shrinking window.
  ///
  /// Below this the sidebar and the content between them already have less
  /// than [sidebarMinWidth] + a readable measure, so the member list — the
  /// least-consulted of the three panes — is the first to become an overlay.
  static const double breakpointExpanded = 1100;

  /// Where a docked sidebar stops fitting at all.
  ///
  /// [sidebarMinWidth] plus a chat column narrow enough to still hold a
  /// message row lands just under 700, so below this the sidebar overlays too
  /// and the content runs edge to edge.
  static const double breakpointMedium = 700;

  /// How wide a DM conversation header must be before each status chip earns
  /// its place.
  ///
  /// Keyed off the header's *own* width rather than the window's `LayoutMode`.
  /// A medium window docks the sidebar **and** the DM list, so the conversation
  /// beside them is narrower than the whole content column is on a phone —
  /// sizing the chips by window mode is exactly what let the header overflow.
  static const double dmHeaderTierChipMin = 300;
  static const double dmHeaderEncryptedChipMin = 460;

  // ── Panel workspace ───────────────────────────────────────
  /// Gap between the floating panels, and between them and the window edge.
  static const double panelGutter = 10;

  // ── Window ────────────────────────────────────────────────
  /// The smallest a desktop window can be dragged to. Below [breakpointMedium]
  /// the window gets the phone layout, which works down to a narrow phone, so
  /// this is about the width of one; with no floor at all the window could be
  /// squeezed to a strip one line high with nothing usable in it.
  ///
  /// Linux sets the same numbers in its runner (`my_application.cc`), where
  /// GTK keeps them; change both together.
  static const double windowMinWidth = 400;
  static const double windowMinHeight = 520;

  // ── Title bar ─────────────────────────────────────────────
  static const double titleBarHeight = 38;

  /// The widest the title bar's connection chip gets — room for "Can't reach"
  /// and a server name of ordinary length before it ends in an ellipsis.
  static const double titleBarChipMaxWidth = 260;
  static const double titleBarHotZoneHeight = 40;
  static const double titleBarHiddenSidebarPadding = 20;

  /// Where the brand starts on a Mac's title bar: past the system's close,
  /// minimise and zoom buttons, which sit at its left.
  static const double titleBarSystemButtonsInset = 80;

  // ── Server rail ───────────────────────────────────────────
  /// The rail lives inside the sidebar panel, so its width is part of
  /// [sidebarWidth] rather than added to it.
  static const double serverRailWidth = 58;
  static const double serverRailChipSize = 40;

  // ── Sidebar ───────────────────────────────────────────────
  /// Rail + channel column, as one floating panel. Draggable — this is where
  /// it starts, and what it returns to on a double-click.
  static const double sidebarWidth = 346;

  /// How narrow the sidebar may be dragged. The rail takes
  /// [serverRailWidth] of it whatever happens, so this floor is really about
  /// what is left for the channel column: at 260 that is ~200px, still enough
  /// for a channel name and its unread badge.
  static const double sidebarMinWidth = 260;

  /// How wide it may be dragged. Also capped against the window at
  /// [sidebarMaxWindowFraction], so it can never crowd out the content.
  static const double sidebarMaxWidth = 560;
  static const double sidebarMaxWindowFraction = 0.5;

  /// The grab strip between the sidebar and the content. It occupies the
  /// gutter that used to be an empty [panelGutter] gap, so making the sidebar
  /// resizable cost no layout width.
  static const double sidebarResizeHandleWidth = panelGutter;

  /// How long the sidebar takes to open or close. Shared by all three moving
  /// parts — the pinned panel's width, the unpinned panel's slide, and the edge
  /// tab — so they arrive together instead of at three different times. The
  /// curve that goes with it is `AppMotion.panel`; curves are Flutter's, and
  /// this file is meant to stay free of it.
  static const Duration sidebarMotion = Duration(milliseconds: 220);

  // ── Sidebar peek ──────────────────────────────────────────
  // Resting the pointer on the middle of the left edge slides a hidden
  // sidebar out over the content, for a look at a channel without undoing
  // the layout. The last version of this opened on any touch of the edge and
  // shut the moment the pointer left; these are what keep it from doing
  // either.

  /// How far down the left edge the peek's hot zone starts and ends, as a
  /// fraction of the window's height. The middle only: the corners are where
  /// the pointer goes on its way to the rail and the title bar.
  static const double sidebarPeekZoneStart = 0.3;
  static const double sidebarPeekZoneEnd = 0.7;

  /// How long the pointer has to rest in the hot zone. Long enough that a
  /// pointer crossing the edge on its way somewhere else does not open it.
  static const Duration sidebarPeekDwell = Duration(milliseconds: 150);

  /// How long the pointer can be off the panel before it slides away — so
  /// overshooting its edge, or cutting a corner back to it, does not cost
  /// the peek.
  static const Duration sidebarPeekLinger = Duration(milliseconds: 400);

  /// How long a pointer has to rest before a tooltip appears.
  ///
  /// Written out at fourteen call sites, which is fourteen chances for one
  /// button in a row of identical buttons to feel different from its
  /// neighbours. Long enough that tooltips do not flicker up while somebody is
  /// crossing a toolbar on the way somewhere else, short enough to answer a
  /// deliberate hover.
  static const Duration tooltipDelay = Duration(milliseconds: 400);

  /// How long a copy button says "Copied" before it offers to copy again.
  /// A one-time secret's button keeps saying it instead: it is copied once.
  static const Duration copiedHold = Duration(seconds: 2);

  /// The first and the longest wait before central DMs ask central again after
  /// it could not be reached. The wait doubles in between.
  static const Duration centralRetryMin = Duration(seconds: 2);
  static const Duration centralRetryMax = Duration(seconds: 30);

  /// How long after the last remote audio goes before a Windows mic is
  /// published afresh. Long enough for WebRTC to have removed the receive
  /// stream and stopped playout, which a fresh mic must come after.
  static const Duration captureReviveDelay = Duration(seconds: 2);

  /// How long a call on Windows waits after the last of a run of device
  /// changes before moving to the new default: plugging a headset in is
  /// several changes in a row, and each move restarts the call's sound.
  static const Duration deviceChangeSettle = Duration(milliseconds: 500);

  /// How long a call's reconnect may go without a next try before Rift
  /// gives up on it and joins the call again ([LiveKitCubit]'s reconnect
  /// watch). LiveKit's longest legitimate wait, for the network to come
  /// back, is a hundred seconds.
  static const Duration callReconnectStall = Duration(minutes: 2);

  /// How long the mic stays silent after a full reconnect has sent who may
  /// hear it, with anybody's ears shut to you. The server does not answer
  /// the list, so this stands in for its round trip, with room to spare.
  static const Duration voicePrivacySettle = Duration(milliseconds: 500);

  /// The least time between two rejoins for audio receivers that share an
  /// id ([LiveKitCubit]'s receiver check). A fresh connection has none, so a
  /// second within a minute means something else is wrong, and rejoining in
  /// a loop would only take the call away.
  static const Duration receiverClashRejoinGap = Duration(minutes: 1);

  /// The least time between two rejoins over a voice nobody here could hear
  /// (`_SilentVoicesMixin`). A second one soon after means the rejoin is not
  /// what fixes it, and rejoining in a loop would only take the call away.
  static const Duration silentVoiceRejoinGap = Duration(minutes: 2);

  /// How long the notice after such a rejoin stays up: long enough to press
  /// its "Send a report".
  static const Duration silentVoiceNoticeTime = Duration(seconds: 10);

  /// How long a search field waits after the last keystroke before asking the
  /// server.
  ///
  /// Every search field in the app is meant to feel like the same control, and
  /// two of the three that set this said so in a comment while holding their
  /// own copy of the number. Long enough to skip the letters somebody types on
  /// the way to a word, short enough that the results feel like a response.
  static const Duration searchDebounce = Duration(milliseconds: 250);

  /// Right-hand member list. Narrower than the left sidebar — it holds one
  /// short name per row, not channel trees. Hidden it takes no width at all;
  /// it used to leave a 42px strip behind for its reopen button, which is a lot
  /// of window to keep for one icon. `ShowMembersButton`, in the pane's header,
  /// brings it back instead.
  static const double membersSidebarWidth = 232;

  /// How far the member list may be dragged. The floor keeps a name and its
  /// role pill on one line; the ceiling, and the window share, keep it from
  /// eating the chat it sits beside — it is the least-consulted of the three
  /// panes, so it gets the smallest share.
  static const double membersSidebarMinWidth = 200;
  static const double membersSidebarMaxWidth = 420;
  static const double membersSidebarMaxWindowFraction = 0.35;

  // ── Call controls ───────────────────────────────────────
  /// How far above the stage's bottom edge the floating call controls sit.
  static const double callBarOffset = 28;

  /// Kept between the call's control pill and the stage's sides.
  static const double callBarSideMargin = 12;

  /// The stage width the control pill needs to spell out "Leave": its six
  /// 46px controls, their gaps, the divider and the labelled button come to
  /// about 450, plus [callBarSideMargin] each side. Narrower, the button is
  /// its icon alone.
  static const double callBarLabelWidth = 480;

  /// Where the floating call controls' top edge is, measured up from the
  /// stage's bottom: the offset plus 46px buttons in 8px of padding. What the
  /// stage keeps clear, so the controls do not sit on somebody's tile.
  static const double callBarClearance = callBarOffset + 64;

  /// The same for the pill a phone leaves behind when its controls fade:
  /// the call's length and the mic, in a 40px capsule.
  static const double callPillClearance = callBarOffset + 40;

  // ── A stream floating over a chat ────────────────────────
  /// The least width a watched stream floating while its call is off screen
  /// takes (`CallStreamPip`): smaller and a shared screen is unreadable.
  static const double callPipMinWidth = 200;

  /// Kept between it and the pane's sides.
  static const double callPipSideMargin = 12;

  /// Kept clear of the pane's header in a top corner, and of the composer in
  /// a bottom one.
  static const double callPipTopClearance = paneHeaderHeight + 8;
  static const double callPipBottomClearance = 92;

  /// How far in from a floating picture's edge a press resizes it, on the two
  /// edges that move (`PipResizeGrip`): a window's border, about.
  static const double pipResizeEdge = 6;

  /// The square at the corner between those two edges that resizes it both
  /// ways at once.
  static const double pipResizeCorner = 16;

  /// The least width a stream nobody has opened takes on the stage, room
  /// enough for its Watch button above its name and quality. At a person's
  /// width on a phone the three ran into each other.
  static const double streamTileMinWidth = 320;

  /// A person's tile on a stage taller than it is wide: squarer than 16:9,
  /// so a phone's people use the height instead of sitting in a short strip.
  static const double personTileAspectTall = 4 / 3;

  // ── DM calls ──────────────────────────────────────────────

  /// Answer and hang up: round and bigger than any other control, because
  /// they are pressed in a hurry. Above [touchTargetMin] on every platform.
  static const double callActionSize = 56;
  static const double iconCallAction = 26;

  /// The picture of whoever is calling, or being called.
  static const double callAvatar = 88;
  static const double incomingCallAvatar = 44;

  /// The card a call rings on, floating over the top of the window.
  static const double incomingCallWidth = 360;

  /// The faces of whoever is watching a stream, in its top corner: small
  /// enough to sit at the name badge's height, and at most this many before
  /// the rest become "+N".
  static const double streamWatcherAvatar = 20;
  static const int streamWatchersShown = 4;

  /// How much of a DM conversation's height its call takes on a desktop
  /// until the user drags it: enough for two tiles side by side, leaving the
  /// messages readable.
  static const double dmCallStageShare = 0.46;
  static const double dmCallStageMin = 240;

  /// What a dragged split always leaves the messages: a few lines and the
  /// composer. Drag further and the answer is Expand, not a sliver of chat.
  static const double dmCallChatMin = 200;

  /// The grab strip between a DM call and its messages.
  static const double dmCallHandleHeight = 10;

  /// The messages beside an expanded DM call.
  static const double dmCallSideChatWidth = 360;

  /// Settings' nav panel. Narrower than the home sidebar — it holds three
  /// labels, not a channel tree.
  static const double settingsNavWidth = 264;

  /// How wide a page of settings is allowed to get, however wide the window
  /// is.
  ///
  /// A settings row puts its label at one edge and its control at the other,
  /// so an unbounded row on a 1500px window leaves a switch some 900px from
  /// the words it belongs to, and the line explaining it runs to about 130
  /// characters — roughly twice a comfortable measure. One pane already
  /// capped itself and three did not, which is how the same screen came to
  /// disagree with itself about how wide a setting is.
  ///
  /// Applied once by the settings screen, so a pane cannot opt out of it.
  /// A *control* inside a pane may still be narrower than this — a theme
  /// picker or a segmented choice is sized to its own content.
  ///
  /// 760 rather than a rounder number because the widest thing on any pane is
  /// the row of four palette cards, and at 720 it wrapped with the last one
  /// alone on a line of its own. It is the same measure the self-host console
  /// holds its whole column to, which is the other place Rift writes a
  /// paragraph next to a control.
  static const double settingsMeasure = 760;

  // ── Message rows ──────────────────────────────────────────
  /// Left/right padding on a message row. The design's rows run wider than
  /// the panel's own padding so the text has room to breathe at the edges.
  static const double messageRowHPad = 20;

  /// The avatar gutter. Continuation rows leave it empty, which is what makes
  /// a group read as one block of speech rather than repeated headers.
  static const double messageGutter = 34;

  /// The rule down the left of a message a jump has just landed on. Wider
  /// than a hairline on purpose: the tint behind it fades, and this is what
  /// is still legible in the last third of that.
  static const double messageFlashRule = 2;

  // ── Chat composer ─────────────────────────────────────────
  /// Every control in the composer row (attach, emoji, mic, send) is a square
  /// of this size, and the text field is floored to it, so the icons and the
  /// text share one centre line whatever the font's metrics are.
  static const double composerControlSize = 36;

  /// [composerControlSize] on a phone. The composer row is the most-tapped
  /// strip in the app, and 36 is a pointer's target, not a thumb's; the field
  /// is floored to this too, so the row stays on one centre line.
  static const double composerControlSizeTouch = touchTargetMin;

  /// How wide the icon controls are on a phone: the full touch height, a
  /// little narrower. Four 44px squares left the text a field so thin that a
  /// short message wrapped; send keeps the whole square, as the one control
  /// that has to be hit first time.
  static const double composerIconWidthTouch = 40;

  /// The gap either side of the composer on a desktop, and the live bar
  /// above it, which lines up with it.
  static const double composerSideInset = 14;

  /// The gap either side of the composer on a phone, down from a desktop's
  /// [composerSideInset] — the panel is the screen there, and the field needs
  /// the room.
  static const double composerSideInsetTouch = 8;

  /// The most of the chat's height the live bar may take opened, before it
  /// scrolls inside itself. More on a phone, which has so little to start.
  static const double liveBarMaxShare = 0.5;
  static const double liveBarMaxSharePhone = 0.6;
  static const double composerIconSize = 19;
  static const double composerLineHeight = 1.4;

  /// Room above/below the composer text, applied as a plain symmetric padding
  /// rather than the decorator's `contentPadding` so it can't bias the text.
  static const double composerFieldVPad = 4;

  /// From this size up a staged file can be sent unencrypted. Below it the
  /// choice is not worth a control: sealing takes a few milliseconds.
  static const int plainAttachmentMinBytes = 26214400; // 25 MB
}
