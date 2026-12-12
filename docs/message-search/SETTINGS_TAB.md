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
  it is one column. The tab says "channels or DMs", never "conversations",
  which read as a count of messages.
- **The box applies on Enter or when it loses focus, never per keystroke.**
  A level change trims at once, so typing "5000" must not pass through 5
  (trimmed to 50) on the way.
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
