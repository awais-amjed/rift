# Search settings: a tab of its own

Approved Dec 12 2026, from option A of the design canvas "Rift — Search
settings tab".

## Why

Search's settings sat inside General, and the level was four fixed choices.
The owner wants search to have its own tab, the number kept to be any
number with "keep everything" still offered, and the tab to show which
servers can be searched and which need an update.

## What it is

- **Settings → Search**, its own tab after Activity, with a magnifier. Not on
  the web, which keeps no history. Gone from General.
- **Messages kept:** two segments, **Newest** and **Everything**. Under
  Newest: "Keep the newest [ n ] messages", a number box, with quick picks
  **50 · 500 · 1,000 · 5,000** under it. Any whole number from **50 to
  100,000**; outside that it is clamped. A line under it estimates the
  space, worked out as today (`SearchEstimate`), and follows the box as it is
  typed. On a wide tab (design D on the canvas) it is a settings row,
  "Per channel or DM" and its line on the left and the segments at the right
  edge, then a bordered panel across the width: the box on the left, the
  picks on the right of the same line (under it where they do not fit), and
  the estimate below a hairline. With Everything the panel holds only the
  estimate. Stacked at the right edge, the controls were cramped. On a phone
  (Dec 13 2026, the canvas's phone row, option A) the segments span the
  width over the same panel: "Keep the newest" on a line of its own over a
  box that fills the row beside "messages", the four picks splitting the
  row evenly, the estimate under a hairline; the warning is a banner and
  Cancel and Save share the width. One loose column read cramped there.
  The phone's helper line is "For each channel or DM, newest first."; the
  warning says what is dropped. The tab says "channels or DMs", never
  "conversations", which read as a count of messages.
- **Nothing applies until Save** (Dec 13 2026, the owner's call). A level
  change trims every channel and DM at once, and raising it downloads them
  all again, so when each press applied at once, flipping between Newest
  and Everything deleted and fetched the history again every time. The
  segments, the box and the picks change a draft that the estimate follows.
  **Cancel** and **Save** show under the panel only while the draft differs
  from what is kept, and Enter in the box saves too. A draft that keeps
  fewer says that saving deletes the older ones from this device. Cancel
  puts back what is kept; leaving the tab drops the draft. An empty box
  can't be saved.
- **On this device:** the space used, and how many messages from how many
  channels and DMs, with **Clear…**.
- **Servers:** one row per server in the list, with its icon, then a status:
  - **Needs an update** (amber, first): it answered that it can't tell this
    device about deletes. A line says search can't find anything there until
    its owner updates the server.
  - **Not checked yet** (grey): never asked; Rift asks when it reaches it.
  - **Searchable** (green), with the messages kept from it (its channels and
    its server DMs).
  - **Direct messages** (Rift account DMs) as a row too, shown once central
    has answered; after a sign-out the answer is dropped with the scope, so
    the row goes.
  - A server you are banned from is left out: its catch-up asks nothing, so
    it has no state to show.
  - A count beside the title: "1 needs an update" / "2 need an update", only
    when one does.

## Download progress

Approved Dec 12 2026, option A of the canvas's "Download progress" row. The
owner asked whether the phone shows the download anywhere; it has no
notification and no OS job, so the tab shows it.

- **A status line** under "On this device", with what the download is doing:
  - **Downloading older messages** (a pass over a server), or **new
    messages** (what rang in a conversation nobody has open).
  - **Paused**, and why: in a call, a game running, on mobile data, or the
    battery low, each with when it carries on.
  - **"<Server> didn't answer"**, trying again shortly, after a refusal.
  - **Up to date** once every pass this run finished; **Stopped for now**
    when one was let go after its refusals (it tries again within the hour);
    **Not started yet** before the first pass.
- **Each server's row** adds how far its pass got: "4 of 12 channels and
  DMs", "all 12 channels and DMs" ("DMs" alone for Rift DMs), or "waiting
  its turn" while another is read. The one being read has a bar under its
  count, and its chip says **Downloading**, **Paused** or **Trying again**.
- **The counts follow the download** while the tab is open: read again at
  most every 2 s while pages land.

Progress lives in memory (`SearchBackfill` reports a `BackfillProgress` into
`SearchProgressCubit`), so it counts from when Rift started; a server not
reached yet this run shows only its count. A new index (Clear…, a level
change, another vault) forgets every pass's reach at once
(`SearchIndex.generations`), and a server that leaves the list, or can no
longer be searched, takes its reach with it, so neither holds the line at
"Stopped for now". Inside one channel there is no
bar: a server does not say how long a history is, so with Everything the
count rising is the progress.

Considered: **B**, one card with the server, its reach and what comes next,
the list unchanged; **C**, no status line, each row's chip carrying the
state and the reason. A was picked: the line answers "is it working?" at a
glance, and each server's reach sits in the list already read.

## Pausing the download

Asked for by the owner, Dec 12 2026. Under the status line, **Pause the
download**, one switch each:

- **During calls**, off by default: Rift is mostly open during calls, and a
  download that waited them out left someone who only opens it then with no
  history, without saying why.
- **While a game runs**, on by default, on a computer only: a phone cannot
  tell a game is running. Off, the download no longer turns the game watcher
  on either.
- **On mobile data**, on by default, on a phone only.

Hints say what each is good for ("Best for smooth games."). A low battery
always pauses it and is not offered. Saved per device in `AppState`
(`searchPausesInCalls`, `searchPausesInGames`, `searchPausesOnMobileData`).

## The setting

`SearchLevel` stays the name and the `searchLevel` key in `AppState`, but
becomes a value: `keep` is a number, or null for everything. Saved as the
number, or `"everything"`. The four fixed values development builds saved
read as 50, 1,000, 2,000 and everything; anything unknown, or nothing, is 50. The index's own
level note (`SearchStore.applyLevel`) already takes any number.

## Approaches considered

- **A (chosen):** Newest/Everything segments, a number box, quick picks.
  Exact numbers, common ones one tap away.
- **B:** a slider from 50 to 25,000 ending in Everything. Quick, but no exact
  number.
- **C:** today's dropdown plus "Custom…" opening a number box. Least change,
  but your own number is hidden behind a menu item.

## Left to the builder

The per-server counts come from one grouped count in the index. Layout,
widget split and wording beyond the above follow the canvas and the house
rules (`AGENTS.md`, `CODE_STYLE.md`).
