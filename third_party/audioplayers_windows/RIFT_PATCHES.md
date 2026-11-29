# audioplayers_windows, kept here and patched

The Windows side of `audioplayers`, `audioplayers_windows` 4.4.1 as published
on pub.dev (from [bluefireteam/audioplayers](https://github.com/bluefireteam/audioplayers),
MIT — see `LICENSE`). Kept is what an app builds with: `windows/` and
`pubspec.yaml`, the latter without the workspace resolution and the dev
dependencies. `pubspec.yaml` at the root swaps it in with
`dependency_overrides`; `audioplayers` itself stays on pub.dev.

Every change is marked `RIFT PATCH`.

## Why

The plugin opens a player's source on a detached thread that it handed a
bare pointer to the player. Disposing the player while that thread was still
opening the file deleted the player under it, and the thread then called into
the deleted player: an access violation reading `0x198` in
`audioplayers_windows_plugin.dll`, which took Rift down. The soundboard does
exactly that when a clip is pressed again, or a fifth one pushes the oldest
out, while the last is still loading. Seen in a friend's bug report on
Nov 29 2026 (2.2.0-beta.10, Windows 10, pressing soundboard clips quickly),
and reproduced Nov 30 on the Windows 11 VM by clicking a clip's "Play it here"
in Manage server → Soundboard in bursts while the VM's CPU was busy: the same
crash, same address.

The changes:

- The plugin keeps players in `shared_ptr`s, and the thread opening a source
  holds one, so a dispose never deletes a player still in use.
- A player disposed while its source was opened does not hand the source to
  the engine, which `Dispose` has shut down.
- Every event to Dart goes through `Emit`, under a lock `Dispose` takes before
  it clears the event handler, which the plugin destroys straight after. An
  event from the opening thread or the engine's threads could otherwise reach
  a handler already destroyed.

## When this can go

When upstream stops handing its source thread a bare pointer (still so in
4.4.1 and in 5.0.0-dev.0 on `main` as of Nov 30 2026; their issue #1911 looks
like this crash). Then delete this folder and its override.
