# Calls in depth

How voice, video and screen sharing work underneath, with the measurements and
the bugs behind each choice. `ARCHITECTURE.md` §5 is the overview — what a call
is, who holds its key, what the server can see — and this is the detail it
leaves out. Headings match the ones cited from the code.

## A stream is part of being in the call

A share is a connection of its own, so it does not go where the call goes, and
the app holds the two together from both ends. The sharer's app follows every change of its call in one
place (`LiveKitCubit.onChange`, `LiveKitState.leftCall`) rather than at each way
out, and a share that finishes starting after its call has gone ends at once. A
desktop share still starting when its call is left is stopped where it waits:
under Wayland the desktop's picker can stay up for minutes, and Rust's start
gives up when a stop comes while it waits for the first picture
(`session::open_capture`), so a window picked after leaving never goes out. The
share's connection joins the room only after that picture: viewers see a share
the moment its connection is in, a tile, Watch and the stream's sound, and
joined first, everybody saw one for as long as the picker was up, and one the
sharer then cancelled (found Nov 30 2026; the reorder passed the Linux live
share tests the same day). One that comes up in the room a rejoin or region
change has just left follows the call as soon as it is up.
Everybody else's app leaves out, and silences, any share whose owner's connection
is not in the room (`sharesWithoutOwner`), whatever the sharer's app did, and
brings it back when the owner is. A region change or a rejoin puts the call in a
new room, so after every join the share follows it (`ScreenshareCubit.followCall`): on a desktop its connection is
replaced and the picture published again, keeping the capture, so a Wayland
portal is not asked a second time; a shared app's sound is started again; on the
web and on a phone, where a share can start only from a click or fresh consent,
it ends and the sharer is told. A share left in another call ends, and so does
one whose call failed to come back: it can reconnect with the token it holds
when the call cannot get a new one, and would stream on to a room the sharer is
not in. The share's own connection reconnects by itself as well. A full
reconnect has the SDK publish its tracks again under new sids, so Rust finds
the picture and its sound by source (`room::published`), never by the sid it
published them under; until Nov 28 a codec change after one left the old
picture up, frozen, beside the new one. The server forgets the attributes a
share set, so its size, rate and pause are told again then, and on the
participant a move puts in place; and a picture the SDK failed to publish
again is published by Rust. A share connection that gives out waits half a
minute for the call's own rejoin to take it along, and ends if nothing does
(`room::GAVE_OUT_WAIT`). Seen Nov 29 on Linux in Rust alone: a screen share
whose connection the server removed (`RemoveParticipant`, so
`ParticipantRemoved`) logged that it gave out at once and ended itself 30 s
later, with a viewer still in the room. Seen the same day in the app on
Windows 10, with firewall rules refusing the share's sockets and every new one
while the call's stayed up: the SDK's reconnects gave up after 48 s, and the
share ended itself 30 s after that, the call carrying on. The sound share's
copy of the wait is the same code and was not driven. Viewers keep
watching a stream that drops out and is back within half a minute
(`WatchResume`), whoever's connection it was that dropped. After the viewer's
own rejoin the sharer is already in the new room, so no publish announces the
stream and its subscription is the first word of it. That subscription comes
inside `room.connect`, before the room is in the cubit's state, so the stream is
sent through Rust, as a press of Watch would send it, once the room is
(`_receiveResumedPictures`); until Nov 21 it stayed on the call's own
connection, which plays no H265 (seen with two clients and a rejoin packet).
A desktop share stopped while the Wayland screen picker Rust opened is up closes
that picker with its portal session, and the capture thread ends within a second
(`portal::open`'s `cancel`, since Nov 28; until then the picker stayed open and
the thread waited on it, checked Nov 21). Seen on GNOME 50 by reading the
portal's windows over AT-SPI: "Share Screen" there while the picker waited, gone
after the cancel (`live_portal_closes_a_picker_no_longer_wanted`). The same test
on KDE Plasma 6.8 (Fedora 45, xdg-desktop-portal-kde 6.8.3), Nov 28, by
screenshot: "Screen Sharing Requested" up at 3 s, gone at 8 s, the open
answering in 5.03 s. From the app (Leave while the picker is up) it was seen on
GNOME only. libwebrtc's own picker, after a fall back to its
capturer, is not Rust's to close.

## A call belongs to its server, not to the selection

A call carries on while its member reads another server, so the call keeps its own
(`LiveKitState.currentServerId`), and everything it asks a server for names
that one: a rejoin's token, a share's, the key it loads and the rotations,
heals and bot seals that follow (`ChannelKeyring` keeps the server it loaded
from). A join that starts from a channel finds the server listing it
(`SessionRepository.serverWithChannel`), since a moderator's move or a resumed
call can arrive while another server is open. Following the selection was a
real bug: the call's key work went to the server being read, failed there, and
the call stayed on a key the rest of the room had rotated off — connected,
with no sound and no streams.

The same holds for what the call draws and plays, and for where it is seen.
`SessionRepository.callServer` names the call's server (published by
`LiveKitCubit`). What the app keeps live about a server — its roster,
presence, soundboard, voice listeners, reports and doorbell — is that server's
`ServerContext`, and `ServerHub` holds one for every server on the list, the
call's server's among them for as long as the call lasts. So the call's tiles read the
call's roster for faces and names, and the call reads it to tell its bots
apart, whose key is a different one; a press is played from the call's
server's library; and our presence entry and voice location stay on the call's
server while another is open, since its presence cubit is alive. A context
nothing holds — a server left — is shut at once. The call's surfaces sit under the call's
server's scope (`CallServerScope`), which its menus, profile and full-screen
stream carry with them, so a right-click on a tile moderates, moves, reports
and messages on the call's server. Every call to a server is bound to the server it
names (`ServerSession`); none falls back on the selection, so a surface that
forgets to name one fails to compile rather than acting on the server being
read. Before this, opening another server mid-call
turned every face in the call into a generated one, silenced the call's
soundboard, and showed everybody still on the call's server that the member
had left a call they were still talking in. Verified Oct 18 2026 with three web
clients on the local stack (`TESTING.md`).

Nothing below the server list reads the selection but `ServerHub`. The open
channel and the server DM list are the selected server's because the hub tells
them when it moves; each keeps the server it was told, and a channel opens on
the server the click names. So a send, a key sweep or a DM read begun on one
server finishes on it, and which server notifications count as "open" is the
one the chat and the DMs say they are on rather than whichever is selected by
the time they ask.

Every server on the list keeps its context from launch until it is left, not
only the selected one. Switching servers used to close one server's presence
and voice topics and join the next one's, then read its call roster and its
first page of members, a round trip each, so on a slow link the Online group
and the people in calls arrived well after the channels. Now they are already
there. It also means a member counts as online on every server they are on
while Rift is open, rather than only on the one they are reading. Each server
pays for its own members only: their presence entries and call moves, on the
socket the unread badges already held open, and two topics each against the
console's allowance of 1,000 per member.

## Joining and leaving, one at a time — [Implemented November 2026]

A join waits on the network twice: for the token and the channel's key, then for
the room. A Leave or another channel pressed in that time used to run beside it,
and neither saw the other. The leave found no room to close, and the join went
on to connect into a call with no Leave button on screen. A quick switch left the
first room connected under the second channel's name. The two also shared one
keyring, so one channel's load could clear the other's keys.

`CallSteps` puts joins and leaves in a line. Each press takes a new turn, which
makes every earlier one stale, and each step runs once the one before it has
finished. What a press means is said at once: Leave empties the call and the
selection, and a join shows "Connecting…" under its channel. The waiting is
done in turn. A join still waiting checks its turn after the token and key,
and again once the room has connected. If it is stale, it stands down without
a word and takes its own room down, listener first, so that room's disconnect
is not heard as the call dropping.

What the call joins with is said when the join starts, and the connect honours
the state as it then is. So a mute pressed while "Connecting…" is kept. What
held the controls in one call (a moderator's mute or deafen, a channel without
Speak) is tied to that call in `LiveKitState.copyWith`, like the voice
allow-lists: a leave or a move lets go of it, and a rejoin of the same channel
keeps it.

A key rotated while the connection was out is asked for again when the room
comes back (`RoomReconnectedEvent`) and when the server's socket does
(`ServerRealtime.returned`), since the doorbell that announced it is not rung
twice. A call the SDK gives up on is left through `disconnect`, the same way as
pressing Leave. Verified on Linux on Nov 21 2026 (`TESTING.md`).

A track unpublished while it was still being published leaves its sender with
no track by the time LiveKit sets up the track's encryption, and libwebrtc,
asked for a frame cryptor on that sender, read the missing track and crashed
the app (a bug report from Linux, Nov 23 2026, mid-call; what unpublished it
is not in the log). LiveKit's E2EE manager now passes over a publication that
is no longer listed, and flutter_webrtc refuses a frame cryptor for a sender
or receiver with no track (each copy's `RIFT_PATCHES.md`). Reproduced and
fixed on Linux on Nov 24 2026 (`TESTING.md`).

## A call that loses its connection — [Implemented December 2026]

LiveKit reconnects a call by itself, first by resuming the session and then
by a full reconnect, a fresh join under the same identity. Rift joins the
call again from the start, with a fresh token, when LiveKit gives the call
up (`VoiceRejoin`). Each try ends in the next one, in the call coming back, or
in the call given up, so the chain has to end, and twice it did not:

- A full reconnect's socket that does not open is followed by a request
  asking the server why, and that request had no timeout. On a connection
  that stopped answering, the reconnect waited on it until the server came
  back. A full reconnect has already let go of the publisher, so meanwhile
  every unmute failed with "publisher is closed".
- A server's `Leave` with `DISCONNECT` that arrives during a full reconnect
  closes the engine for good, and the room dropped the event, as it drops
  every disconnect while a full reconnect runs. Nothing then tried again or
  told Rift, and the call sat reconnecting until somebody left it. The
  usual sender is the server meeting the reconnect's own earlier join, let
  in late once it could be reached, as a duplicate identity.

Both are patches to the SDK's copy (`third_party/livekit_client`, patches 17
and 18). Behind them Rift watches a reconnect (`K.callReconnectStall`, two
minutes): one that goes that long without its next try is given up and the
call joined again. A duplicate identity during a reconnect is joined again
too: an identity names the device, so the other connection is this
device's own. Outside a reconnect it is not: two tabs of one browser share
a device, and joining back would put the other out in turn.

An unmute that fails while the call reconnects says so ("Your call is
reconnecting…") rather than blaming the mic. One that fails on a room the
call has since left is dropped: the rejoin already did what was pressed.

From a friend's report on Windows (Dec 3 2026): unmuting failed for an hour
after their connection dropped, each time with "Rift could not open your
microphone". Reproduced and fixed on Linux on Dec 4 2026 (`TESTING.md`).
What LiveKit does during a call now goes into the app's log
(`LiveKitLog`): its warnings in a release build, its detail in a debug one,
so a report shows where a reconnect stopped.

## Hiding your voice from somebody — [Implemented October 2026]

"Hide my voice from them" is the other direction from a mute for yourself:
they stop hearing you, in every call, until you take it back. It is this
device's setting, kept like a mute for yourself (`AppState.voiceHiddenFrom`), and
nobody is told, not even them.

**The SFU enforces it, not their app.** Your app tells LiveKit who may subscribe
to your tracks (`VoicePrivacy`), and the server sends your microphone to nobody
else, so a modified app hears no more than a stock one. LiveKit has no "everyone
but these", so once anybody is hidden the call runs on an allow-list: everyone
present is named, a hidden person with every track of yours except the
microphone, and all of their connections (each device, each share) are covered,
since the list goes by user id. Somebody who joins later hears you once your app
has named them, about a fifth of a second after they arrive. A track you publish
is named only by the next list, which never names the microphone. While anybody
is hidden, the microphone is not published inside the connect: it waits until
the first list has gone, or it would reach everyone present before the list
could. Verified Oct 14 with the Linux app against a local LiveKit and scripted
listeners (`TESTING.md`): the hidden person, and their second device, received
nothing, including across a rejoin; somebody arriving later got the mic as they
joined; hiding mid-call cut them within a second; and un-hiding reconnected them.

A **full reconnect** is a new session on the server, which lets everybody
subscribe until told otherwise, and LiveKit publishes the microphone again
before the app hears the call is back. So while anybody is hidden, the
microphone sends silence from the moment the call drops until half a second
after the list has been sent for the new session (`K.voicePrivacySettle`): the
server does not answer the list, and the sound travels apart from it, so sound
let out with it could reach a hidden person before the server had read it. An
unmute during the reconnect stays silent too, and a call that never comes back
lets the hold go with it. A hidden person may be subscribed for that moment, but
only to silence. Leaving keeps the last list until the room is gone: a phone
keeps the room up for its page slide, and somebody joining then was sent one
that let everyone hear you (Nov 21 2026). Verified Oct 14 with three forced full reconnects
(`sendSimulateScenario`) while speech played into the test mic: the hidden
person was never subscribed, and everyone else had speech again within a
quarter of a second.

What it does not hide: they still see you in the call, and your speaking ring,
which comes from the server's active-speaker reports (*Speaking indicator*).
They also hold the room key, so it rests on whoever runs the server's LiveKit
forwarding as told.

**Everyone but one, for one call.** A participant's menu also offers "Talk
only to {name}", which is the same allow-list with everybody hidden but
that person (`LiveKitState.voiceOnlyFor`, `VoicePrivacy`'s `onlyTo`), bots
included; somebody hidden in every call stays hidden even if they are the one.
Its counterpart for listening is "Mute all except {name}"
(`LiveKitState.listeningOnlyTo`): everyone else's voice, shares and soundboard
clips are held here the way a deafen holds them (`hearsRemoteAudio`), leaving
each person's own mute and volume as they were, and the one person's own mute
comes off. A held person shows as muted, in the sidebar, their menu and their
card, and unmuting them lets them through beside the first
(`LiveKitState.holdsVoiceOf`). "Talk only to {name}" works the same
way round: somebody it hides from shows as hidden from, and "Stop hiding my
voice" lets them hear you beside the first (`withholdsVoiceFrom`). Before Nov
10 2026 each menu offered the opposite, and "Hide my voice from them" on a
person already hidden put them on the list for every call. Both last for the call they were set in: a rejoin of it keeps them,
and leaving or moving to another channel drops them. Verified Oct 24 2026 with
two Linux debug clients on the local stack (`TESTING.md`).

## What a share sends, and to whom — [Implemented October 2026]

A viewer receives a share only after pressing Watch, so most shares spend
time with nobody watching. The share's connection turns on LiveKit's
**dynacast**: the server tells the sharer to stop sending a picture nobody
receives, and libwebrtc stops encoding it (a GPU share's encoder carries on,
and WebRTC drops its frames). It pauses about 10 s after the last
viewer goes. The next viewer's first picture comes within a second. Calls had
it already, for cameras.

A share sends **one picture**, not simulcast's two or three sizes. Tried Oct
6 2026: on VP8 a second, half-size picture let a viewer on 2.5 Mbps watch at
30 fps where one picture gave them nothing, and stopped their requests for a
fresh picture costing everybody else full frames. But it does not reach what
Auto picks. libwebrtc turns VP9 simulcast into layers inside one stream and
holds it to its camera bitrates: a share set to 6 Mbps sent 2. Real VP9
simulcast needs a setting LiveKit's Rust SDK does not expose. And the path
the GPU's H264 goes through carries one picture.

A share's **sound goes out as music**: stereo Opus at 128 kbps, with no DTX
and none of the mic's processing. DTX is made for a voice. Opus takes quiet
sound for silence, stops sending, and the far end plays a flat hiss in its
place. The Rust SDK turns it on by default, and a desktop share had it until
Nov 14 2026. A quiet stretch of a game came through chopped then, while its
loud parts were fine. `live_share_sound_reaches_a_listener_in_stereo` now
fails on `usedtx=1` in the Opus line the sender negotiates. A browser's
share and both bot SDKs had it off already. RED, Opus's spare copy of each
packet, is off as well. Both SDKs leave it out of an encrypted call, and
every call is encrypted.

## Switching what a share shows — [Implemented November 2026, Windows and Linux]

A running desktop share can move to another screen or window from its menu
(**Switch screen or window**) without stopping. It keeps its connection, the
share's own participant, so whoever is watching goes on watching: before it,
the only way was Stop and share again, which gave viewers a new stream, and
they often had to press Watch again. Phone and browser shares have no such
item.

The dialog opens in a switch mode: Screen or Window, then the list, whose
button says Switch. It asks nothing about quality, which the menu changes
live already. The source shared now is marked **Sharing now** in the list,
from Rust, which knows what it captures, and cannot be picked. A switch
always shows the list, even of one screen, where a new share starts on a
lone screen at once: that screen is likely the one already shared.

**The order differs by platform.** On Windows the old capture stops before
the new one starts: a share has one GPU device, and a screen can be
duplicated once per process. The pick was made in Rift's own list, so the
gap is only the capture's start, about 200 ms window to window. On Linux
the new capture starts beside the old one, and the old one stops at the
new one's first picture. Under Wayland the desktop's picker comes up only
after the switch is asked, and viewers keep the old picture while it is
open. A Stop pressed while that picker waits ends the share at once
(`screenshare::stops`), and a picker closed without a choice says nothing
and leaves the share as it was. A Mac's switch goes the same way, through
Apple's picker (*A Mac's share is picked in Apple's picker*, below).

**What the viewer sees.** A GPU share re-encodes on the same track at the
new size. A VP9 switch between sources of one size keeps everything, and
nothing blinks. A switch to a minimised window on Windows takes the picture
down and waits ("Paused — the shared window is hidden" for the viewer); the
window's opening publishes a fresh one at whatever quality was set
meanwhile, and the viewer gets it without pressing Watch.

**Sound follows the new source.** On Windows a window's sound is its
process's, and a screen's is everything but Rift. On Linux a switch to a
window with sound on asks for its sound the way a new share does (the
sound step); a switch to a screen keeps the sound already chosen.

**If the new source fails**, Linux and the Mac still have the old capture
running, so the share carries on and the sharer is told. On Windows the share ends with
the reason, as a failed quality change does.

**Windows 10 lists screens with libwebrtc's DXGI capturer,** which
duplicates every output to count them and leaves out a GPU whose output
this process is already duplicating. While Rift's own duplication held the
shared screen, the list showed only the other screen, and the dialog took
it for the only one and switched to it, unasked (Nov 20 2026). The shared
screen is now put back in the list (`sources::with_shared_screen`) where the
last list shown had it: libwebrtc lists screens by GPU, not by display
number, and the dialog names a screen and keeps its pick by place, so put
back by number the shared screen was renamed and the pick landed on the
other one. It has no thumbnail there, and the mark stands in. Not fixed: while
libwebrtc's own capturer runs a share, its screen list stays as it was when
the share started, so a screen attached mid-share is not offered until the
share ends.

Verified Nov 20 2026 with a Linux viewer watching throughout, sound read off
its output: Linux X11 and Wayland switches (owner driving), and in the
Windows 11 VM on its NVIDIA GPU, H264 window to window, window to screen,
screen to a minimised window with a quality change while it waited, and a
VP9 switch of one size; in the Windows 10 VM on its NVIDIA GPU with two
screens, the shared screen marked in its place while Rift's duplication held
it, then screen to screen, screen to window and back. Not proven: a real X11 screen (Xwayland films a black
one), and a Linux window closing after its new capture has started.

## A Mac's share is picked in Apple's picker — [Driven on a Mac Dec 2 2026, libwebrtc's VP9 capture]

ScreenCaptureKit lists only its picker's placeholder, never the screens, and
capturing without the picker brings back macOS's prompt to allow it, so a
Mac share is picked in Apple's own picker (`HostPlatform.picksShareSourceInApp`
is false, as under Wayland). The dialog's Entire screen and A window close it,
with no list, thumbnail or permission check, and libwebrtc's ScreenCaptureKit
capturer puts the picker up as it starts: a screen through its screen capturer,
whose picker offers displays only, and a window through its generic one, which
offers windows beside displays and opens on displays. The picker grants the
capture itself, per share, so Rift never asks for Screen Recording.

The picker waits on a person, so the capture says so as it starts
(`Progress::Picking`) and the share waits up to 10 minutes for a choice, as
for the Wayland portal; the pick starts the first picture's usual 10 s. libwebrtc
reports a picker closed without a choice, one that could not open and a
stream macOS would not start all as the same permanent failure, so Rift
listens to the picker beside it (`screenshare::picker_mac`, an Objective-C
observer on the app's `SCContentSharingPicker`) and words the failure by its
answer (`picker::why_no_picture`): closed without a choice is the portal's
words exactly, which the app takes as nothing to say, and anything else is a
failed start with its reason. Only a new capture's picker counts, the one with
no stream yet; one asked from the menu bar for the running stream is
libwebrtc's to follow.

A switch starts its new capture beside the old one, as on Linux, so Apple's
picker comes up while viewers keep the old picture, and a cancel leaves the
share as it was. libwebrtc's capturers each take only their own picker's
answer, by stream, so the running one is not moved by the new pick.

The share's capture and processing threads run at user-interactive quality
of service (`priority::raise_this_thread`), as Windows raises their priority.

Opening the picker on windows for A window needs libwebrtc's window capturer
to be ScreenCaptureKit's with only the single-window mode, a patch to the
Mac's libwebrtc build (the LiveKit fork's `rift-mac-picker` branch, not yet
built); Rift then asks for a window capturer instead of the generic one
(`sources::window_type`).

Driven on a Mac mini on Dec 2 2026, watched from Linux: a screen picked
26 s after the picker opened, and a switch picked after 28 s, both started
(before this the pick had to land within the first picture's 10 s). A
cancel said nothing, on a new share and on a switch, and the share went on.
The generic picker, "Share a Window or Entire Screen", picks a window by
hovering it. Stop Sharing in the menu bar ends the share in Rift. A call
that ends while the picker is up leaves the picker on screen; a pick in it
then starts nothing.

The menu bar's own Add Windows… and Change Shared Content (macOS's, while a
share runs) are not offered: what is shared changes through Rift's Switch,
which starts a new capture at the new content's size. Offered, libwebrtc's
capturer followed them into the stream it had, so a window changed for the
screen went out at the window's size, letterboxed, and choosing the screen
there made macOS ask for Screen Recording (replayd, not Rift; Dec 2 2026).
Rift turns them off in the picker's default configuration before each
capture starts (`picker_mac.m`), which libwebrtc keeps, setting only the
picker's modes; Rift's own stream turns them off too (`sck_capture.m`).
Driven Dec 4 2026: the menu bar's panel for a VP9 window share showed only
the window and Stop Sharing.

## A phone's share — [Implemented November 2026]

An Android phone's share goes through LiveKit's SDK, on MediaProjection, not
through Rust. Since Nov 6 2026 it opens with a dialog of its own
(`SdkShareDialog`, which a browser's share has too), made from the desktop dialog's sections and followed by
Android's sheet, which asks what to share. What the phone can send is offered
whatever it does to the phone (`PhoneShare`): how warm it gets is the person's
call, and a better phone may not mind.

- **Resolution:** the screen's short side and the heights below it, from 360p.
  Upstream's plugin always captures the whole screen and ignores the constraints,
  so our copy reads a size of its own (`riftShortSide`,
  `third_party/flutter_webrtc/RIFT_PATCHES.md`) and keeps the screen's shape.
- **Frame rate:** 15, 30 or 60, and 120 where the screen can run it (`ScreenRates`
  reads the screen's modes, not its current rate, which an adaptive screen lowers
  when little moves). Android's capture has no rate of its own: it sends each frame
  the shared app draws. The Clock app's stopwatch draws about 17 a second and sends
  that at most. On Nov 6 2026, at 1080p and 120 fps in H264 on the SM-A566B's 120 Hz
  screen, two samples of the sender's stats read 86 and 109 captured a second and
  71 and 76 encoded, at 36 and 43 ms a frame, with no adaptation. So the capture
  goes past 60 and this phone's encoder stops short of 120. The owner saw above 60
  on the viewer. A faster phone or a smaller picture has not been tried.
- **Prioritise:** the desktop's three, as WebRTC's degradation preference.
- **Codec:** whichever of VP8, H264 and VP9 `getRtpSenderCapabilities` lists, with
  Auto on H264 where it is listed and otherwise VP8, because libwebrtc does not fall
  back by itself. libwebrtc has no software H264 on Android, so H264 means the
  phone's hardware encoder. The list can also name H265 and AV1, as the SM-A566B's
  does. The picker has neither, and viewers have not been tried on them.
- **Bitrate:** the desktop's: a choice from its ladder, or Auto
  (`ShareEncoding.autoMbps`). A phone's H264 is constrained baseline, so it asks
  more than a desktop's High: 11 Mbps at 1080p and 30 fps, 15 at 1080p and 60, and
  23 at 1080p and 120. It is only a cap: WebRTC follows the connection under it.

A phone opens on its whole screen at 30 fps until its dialog has been confirmed
once (`ScreenShareSettings.phoneSetUp`), since the saved settings before that are a
desktop's defaults. Nothing can be changed during a share. Cameras and iOS are
untouched. The options are passed when the track is published, since
`setScreenShareEnabled` takes none and the room's default would move the camera too.

The cap has to be `screenShareEncoding`. The SDK picks an encoding by the
picture's width and never reads the capture options' parameters, so asking the
capture for 30 fps still sent 15.

A share sends one picture, as a desktop's does (`simulcast: false`), since Nov 6
2026, the owner's call. The SDK's half-size second picture was a second encoder at
a quarter of the bitrate, on weaker hardware than a desktop's, for a viewer the
first picture would be too much for. Such a viewer now gets what a desktop's share
gives them. The figure in the dialog is what is sent, and a server's share limit
holds it. While nobody watches, the encoder stops, and the next Watch starts a new
one (7 Watches, 7 encoders, on the SM-A566B that day). The SDK also names VP8 as a
backup, for the server to ask for if a viewer cannot play H264, with one picture
too. That has not been tried.

A stopped share gives its encoders back at once. Removing the track alone left them
held until the phone left the call, and on a phone that allows 16 the 9th share in a
call, at two encoders a share then, could not open one, so its viewers saw black with no error on the phone. The SDK
now stops the section on Android (patch 12 in `third_party/livekit_client/RIFT_PATCHES.md`,
measured Nov 6 2026), except for a share that grew a backup sender, which keeps its
encoders until the phone leaves the call.

When a phone cannot open the encoder for its share's codec, on Nov 6 2026 with every
H264 encoder held by `screenrecord`, nothing stops. H264 gets `NO_MEMORY`, libwebrtc
moves the sender to VP8 by itself (`libvpx` in the stats) and frames go on being encoded
and sent, yet Cara stayed black, and stayed black after the encoders came free. A new
share on the same connection reached Cara. So `PhoneEncoderWatch` compares the sender's
codec with the track's every 3 seconds. On a difference, someone in another app, the usual
place for a person sharing a phone, gets a notification of its own that pops up, on its own
channel, since the call's notification changes without a sound and was missed. The call's
notification says so too, and a toast does once they are in Rift; the pop-up goes when the
share ends. Frame counts would not do: they look healthy
throughout. The move happens only when a frame arrives, which a still screen now gets
from the repeat below: started in Rift and left untouched, a failed share warned about 2
seconds later, where it had said nothing for 15 samples before the repeat. A share that fails with no codec left to
move to has not been seen and is not caught.

A still screen gets its last frame again. Android's capture delivers a frame only when the
screen changes: on Nov 6 2026 a share of a still Settings page counted no captured frames for
its first 18 seconds, and Cara, clicking Watch on it, stayed black until the phone was
scrolled, since the encoder had nothing to start on. So after a second with no new frame the
capturer has `SurfaceTextureHelper` deliver the last one again, once a second, with a new
time (`third_party/flutter_webrtc/RIFT_PATCHES.md`). Measured the same day on the SM-A566B:
Cara had a picture within a second of Watch on Settings shared alone, with the phone
untouched. The sender then settled at 1 frame a second and 1 to 3 kbps, went to 60 a second
for a video and came back, without adapting. Nobody watching, the repeats are not encoded
(`suspended: true`), though the encoders stay open and idle, as they do for a screen that
moves. A share that has delivered no frame at all has nothing to repeat.

Measured Nov 6 2026 on an SM-A566B (Exynos 1580, Android 17, on battery, not
charging, `c2.exynos.h264.encoder`), sharing YouTube playing a 60 fps video to a
Linux desktop viewer through Rust, encrypted, over Wi-Fi. For 6 minutes the
phone sent 30 fps from about 60 captured, dropped no frames for congestion or a
blocked encoder, and never adapted. The viewer got 2340x1080 at 30 fps and 4–5
Mbps. Battery went from 29.4 to 30.6 °C, skin stayed near 35 °C (33.5 °C at the
start) and Android's thermal status stayed 0. A longer share, and a phone that
is already warm, have not been measured.

Each setting was then sent to the same viewer on the same phone on Nov 6 2026, for
a minute or so each, with the 60 fps video in YouTube. H264 at 720p and 60 fps
arrived as 1560x720 at 60 fps. VP8 at 720p and 60 fps arrived at 59 fps, about 3.9
Mbps. H264 at 1080p and 60 fps, prioritising sharpness, arrived as 2340x1080 at 60
fps, with the phone sending about 6 Mbps and dropping nothing, AP 40.8 °C, skin 36.3
°C and thermal status 0. VP9 played, but this phone encodes it on the CPU
(`libvpx_vp9_encoder`): asked for 720p at 60 fps, WebRTC reported the CPU limited
and the viewer got 1040x480 at about 29 fps. That is a choice left to the person, and
a reason Auto stays on H264.

**Other phones' encoders are the open risk.** Encryption leaves only the byte
after an IDR's NAL header readable, and a viewer finds its PPS from there
(*Encoding a share on the GPU*). An encoder writing slice type 7 pushes the id
past that byte, and about one keyframe in two is dropped, so the viewer freezes
until another arrives. Rust rewrites such a header on a desktop
(`h264::with_readable_pps_id`), but the SDK's path has nowhere to do that. This
phone's encoder writes type 2, with 5 bits used of the 8: read Nov 6 from a short
`screenrecord` through the same encoder, not from the share itself. Qualcomm and
MediaTek encoders have not been read.

## A browser's share — [Built November 2026]

A browser's share goes through LiveKit's SDK too, on `getDisplayMedia`. Until Nov 13
2026 it opened no dialog and took the SDK's defaults: a capture asked for 1080p at 15
fps, a VP8 picture with the SDK's half-size second one, and no sound. The owner watched
one at 720p and 15 fps. Since then it opens the phone's dialog (`SdkShareDialog`), with
the browser's own choices (`WebShare`), and is published the way a phone's is, with
the options on the track.

- **Resolution:** 480p to 4K, as a maximum height (`WebShareCapture`). The browser
  scales a larger screen down, keeping its shape, and does not blow a smaller one up.
  The SDK's constraints asked for a 16:9 size, which an ultrawide screen is not.
- **Frame rate:** 15, 30 or 60, asked of the capture as well as the encoder.
- **Prioritise, Bitrate:** the phone's (*A phone's share*), held to the server's
  share limit, one picture with a VP8 backup.
- **Codec:** whichever of VP8, H264 and VP9 the browser lists, with H264 only where
  the browser encodes it in hardware, as on a desktop (`WebShare.codecsOffered`); a
  saved H264 without it goes out as Auto. Auto
  (`WebShare.autoCodec`) is H264 where the browser says it encodes it in hardware
  (`encodingInfo` for a WebRTC 1080p30 picture, `powerEfficient`), and otherwise VP9,
  one layer as the SDK sends any VP9 share (`L1T3`), with VP8 only where the browser
  has neither. Without a GPU, Chrome's H264 is OpenH264, in software: the owner's
  shares in it on Nov 13 kept up, but it is not offered since. The question gets a
  second to answer, and no answer counts as no hardware: headless Chrome never
  answers. A browser's hardware H264 is the open risk a phone's is (*A phone's share*).
- **Chrome's GPU H264, tried and left.** `encodingInfo` says no in Chrome even where
  its calls encode H264 on the GPU, so Auto there is VP9. Measured Nov 15 2026 on
  Windows (Chrome 157): WebCodecs' `prefer-hardware` said yes, but LiveKit's offer and
  the server's answer put constrained baseline (`42e01f`) first, which Chrome encodes only
  on OpenH264; baseline, Main and High went to `D3D12VideoEncodeAccelerator`. Offering
  High alone encoded on the GPU there, and on Linux (VAAPI) played to a browser and a
  desktop viewer, but on Windows the viewers saw no picture. Both changes were taken
  back the same day: the desktop is where shares matter, and VP9 serves a browser.
- **Sound:** on by default. It asks the browser for the picture's sound; the person
  must also tick the picker's own sound box, and Chrome offers one only for a tab, or
  for the whole screen on Windows and ChromeOS. It goes out as music (no DTX, 96 kbps)
  and mono: the SDK sends no stereo flag for it. Firefox and Safari capture none.

A browser that never confirmed the dialog opens on 1080p at 30 fps with sound
(`WebShare.opening`, the phone's flag). If the sound cannot be published the share ends
whole, since it was asked for with sound. The SDK asks for sound on a copy of the capture
options, made as its own class, so `WebShareCapture` copies itself: the plain copy dropped the
size and rate, and every share with sound went out at 30 fps.

Tried by the owner on Nov 13 2026 in Chrome on Linux: H264 and VP9 picked by hand reached a
phone and a Linux desktop. At 60 picked, Chrome encoded 55 frames a second of a 1920x868 share
in H264 (OpenH264, in software: Linux Chrome had no hardware H264 there), 9.5 ms a frame, with no
quality limitation reported.

## Rift's sounds beside other apps — [Implemented November 2026]

On Android, Rift's sounds play over whatever else is playing and take no audio
focus. That covers the cues, the message chime, the rings, the soundboard and
voice notes: everything played through `audioplayers`.

The player's default is the whole focus, and an app that loses it is meant to
stop and stay stopped. So the cue for a started share or a new watcher paused a
video in YouTube or Jellyfin until it was pressed again. The phone's focus log
showed it on Nov 6 2026 (SM-A566B, `adb shell dumpsys audio`): Rift's request,
then Jellyfin's loss a millisecond later, and only Rift letting go when the
sound ended.

`SoundService.playBesideOtherAppsOnAndroid` sets this once at startup. Setting
a context on Android also writes the phone's audio mode, so doing it during a
call, or giving one player a context of its own, would take the call out of its
communication mode. `test/sound_focus_test.dart` fails on any other caller.

Joining a call is separate and still takes the focus once, through LiveKit's
call audio. On Nov 6 2026 YouTube lost it at the join and took it back when
played again 3.5 s later, and the call's audio mode held until the phone left.

## Where each sound plays — [Built November 2026, Windows and Linux]

Settings has one output device, and under it a fold, **Separate devices**,
that gives three kinds of sound a device each (`SoundKind`, `SoundOutputs`):

- **Calls and soundboard:** what the call's connection plays — voices, sound
  shares, a share watched through the call — on libwebrtc's one playout
  device (`AppState.callOutputId`), and the mic test's playback.
- **Streams:** a watched share's sound where Rust plays it (*Watching a share
  through Rust*), on a stream of its own (`streamOutputId`). A share the call
  watches instead plays with the call: libwebrtc has one playout device per
  process, so a track of the call cannot be sent elsewhere.
- **Sounds:** Rift's cues, through the cue player (`dingOutputId`).

Each starts on "Same as output device", so the fold changes nothing until a
choice is made in it; "System default" there is a choice of its own. Only a
change to the call's device is applied (`Hardware.selectAudioOutput`, by the
settings picker); the stream player is told by the LiveKitCubit and each cue
opens its device as it plays. The fold is not offered on a phone or in a
browser, where a share's sound comes through the call and the cues play on the
system's choice.

**When Windows changes its default.** On Linux the call's "System default" is
WebRTC's own default entry, which follows the system. On Windows it is the
endpoint that was the default when it was applied, and WebRTC's device module
stays on it, so the call follows by hand (`_DefaultDevicesMixin`): on each
device change, 500 ms after the last of a run, the call's output and mic go
where a join would put them now (`AudioDevices.movedTo`), which also carries
the call to the default when a chosen device is unplugged and back when it
returns. WebRTC does not report the default changing on Windows, so the
changes come from the Rust library's own watch (`device_watch`, Windows'
endpoint notifications; PulseAudio's events on Linux). A share's player on the
default asks Windows once a second whether it moved, and reopens there. Before
this, a headset Windows made the default mid-call got the shares watched after
it and not the call. Verified Nov 29 2026 in the Windows 10 VM with two
separate outputs: the share's sound moved within a second, the call 0.4 s
later, and both came back together; the mic moved both ways with the default
input.

**On the Mac** (built Dec 1 2026; on a Mac mini the same day the cues and the
mic test outside a call opened the device chosen; on Dec 5 a rate change under the mic
test ended it with a message, and it ran again at the new rate) the cues, the mic
test and a watched share's sound open their devices through the Rust
library's CoreAudio module (`rust/src/coreaudio`), by the id WebRTC's Mac
module lists each device under, its CoreAudio UID. Like Linux, the call's
"System default" is WebRTC's own entry (id `"default"`), which keeps its audio
engine on the system's default route as it moves, so nothing follows by hand;
Rift's own streams on "System default" use Apple's default output unit, which
moves by itself. WebRTC's module reports devices added and removed but never
the default moving, so the changes come from the same Rust watch
(`device_watch`, CoreAudio's notifications). The fold is on there too, since
the watch connection plays a share's sound.

The soundboard plays with the call. `audioplayers` cannot pick a device on
the desktop, so with one chosen a clip is decoded whole by the system's own
decoders, as a chat video is (GStreamer on Linux, Media Foundation's Source
Reader on Windows, Extended Audio File Services on the Mac;
`clips::decode_sound`), and played by the cue player
(`play_sound`); the player stays for the system default and for a clip that
will not decode or a device that will not open. Before this, clips played on
the system default whatever was chosen. Decoding a two-second clip took
23–57 ms on Linux in each format uploads allow (mp3, m4a, wav, ogg, opus;
Nov 16, `live_sound_decodes_to_stereo`).

A clip in Ogg is decoded by Rift itself, on Windows and the Mac
(`clips/sound_ogg.rs`):
Vorbis by lewton, Opus by the libopus inside libwebrtc. Windows has no Ogg
reader for a desktop app, Media Foundation answering every one with no byte
stream handler, Web Media Extensions or not, and the player goes through
Media Foundation too, so a Windows listener heard nothing from such a clip
(Nov 19 2026). There an Ogg clip takes the cue player even on the system
default. A clip comes from another member, so the decoder refuses one that
says it has more than eight channels or a rate outside 1 to 384 kHz: a file
of under 100 KB stating 255 channels made each press hold about 730 MB on
every listener (found in review Dec 5 2026).

A chat sound in Ogg, and a voice message recorded on the web, which Chrome
and Firefox make in WebM (Opus in Matroska), are decoded the same way on
Windows and the Mac before they play, into a WAV file in memory
(`PlayableChatSound`). AVFoundation reads neither, and a web voice message
said its format did not play on the Mac (Dec 5 2026). `clips/sound_webm.rs`
reads the Opus out of the WebM, including a file whose sizes are not yet
known, which is how a browser writes one while recording. It reads nothing
else, so on Windows a WebM sound it refuses (Vorbis or AAC in Matroska, a
laced one, one over the length decoded) still goes to Media Foundation as it
came, as every one did before, and on Linux to GStreamer; the Mac has nothing
to hand it to (review, Dec 5 2026).
These files come from other people, so the decoders refuse a sound that says
it has more than eight channels or a rate outside 1 to 384 kHz, and mix more
than two channels to one as each packet decodes. A file of under 100 KB
stating 255 channels otherwise made a chat sound hold every channel of 15
minutes before mixing down, about 22 GB (found in review Dec 5 2026).

On the Mac every clip takes the cue player, the system default included.
The player there is AVFoundation's, which tells a file's format by its name,
and the soundboard's cache names its files by a hash, so every clip on the
default device failed to load ("Failed to set source", Dec 1 2026).
So when the chosen output is not there (a headset switched off), a clip the
player cannot read is played by the cue player on the default instead, as an
Ogg clip is on Windows: falling back to the player left it silent (found by
reading, Dec 5 2026).

## A phone's main thread while a call starts and ends — [Implemented November 2026]

On Android the UI runs on the main thread, and flutter_webrtc and audioplayers
answer Dart there too. Most of their calls hand the work to libwebrtc's own
threads and wait. Joining a call opens the phone's call output and its mic, and
a Samsung's audio server takes 100–350 ms to answer (`getOutput`). Any call
that waits on that thread in the meantime holds the screen still. Traced on Nov
13 2026 with Perfetto on the owner's SM-A566B: the Connecting screen stood still
for about 0.75 s, and leaving stuttered halfway through the page's slide.

So Rift keeps its own calls out of that moment:

- A remote track's volume is set only when it changes (`_applyAudioSetting`).
  A new track already plays at 100%, and setting it again waited 361 ms.
- Cues play through Android's SoundPool (`PlayerMode.lowLatency`), which opens
  its output on its own thread. A MediaPlayer opened on the main thread waited
  350 ms. The pool itself is opened at startup (`openCuePoolOnAndroid`),
  because opening it also waits on the audio server, 260 ms when the join cue
  was the first sound.
- What this device can watch (`ViewerCodecs`) is asked as the join starts, not
  once the room is up: 158 ms, asked behind the opening output.
- Leaving, the page slides away first and the room is closed after it
  (`disconnect`, 450 ms on a phone). Closing it waited 116 ms in the middle of
  the slide. The call is heard for that half second more, under the leave cue,
  and a join made in the meantime takes the room down itself.

What is left is LiveKit's own: setting the call's keys and the subscriber's
session description still wait on the opening output, 80–400 ms on the same
phone, now after the Connecting screen has gone. Ending that would mean
flutter_webrtc answering off the main thread. flutter_webrtc also lists the
phone's hardware codecs on the first call of a run (89 ms).

## Watching while Rift cannot be seen — [Implemented October 2026]

A watched stream's picture is turned off while nobody can see Rift: minimised,
hidden to the tray, or covered by another app's window (`_PicturePauseMixin`).
The video publication is disabled, as a deafen disables a voice, so the server
stops sending it and there is nothing to decode or draw. The stream stays
watched: its sound plays on, and the watching attribute is left alone, so the
sharer and the others still see you watching. Once Rift can be seen again the
publication is handed back to adaptive stream (`clearEnabled`,
`third_party/livekit_client/RIFT_PATCHES.md` patch 4); `enable()` would keep it
on for good, drawn anywhere or not. With this client the only viewer, the
server then has nobody to send the picture to, as when nobody watches
(dynacast, above); the sharer's side of that was not read.

A picture that arrives while Rift cannot be seen starts off as well. One does:
a stream that drops out and comes back within `WatchResume`'s 30 s is watched
again by itself, minimised or not. LiveKit's server (1.13) turns a disabled
track back on when it binds it under adaptive stream, so that the client says
what it can see again (`SubscribedTrack.Bound`), and the SDK's `disable()` does
not say anything twice. So such a picture played on unseen until Rift was
restored. The SDK now says it again when the server reports the track sending
(`third_party/livekit_client/RIFT_PATCHES.md` patch 5).

On Windows every decoded frame redraws the whole window, on screen or not. The
engine converts each frame to RGBA on the CPU and uploads it on the raster
thread, so watching a 1080p60 stream cost a laptop 117% of a core in front, 122%
minimised and 105–118% behind a maximised window.

**What counts as not seen.** `AppSeenListener` asks the app lifecycle: hidden,
paused or detached. On Windows the lifecycle did not say it while Dart had a
thread of its own (Oct to Nov 2026): minimising and hiding the window changed
nothing in it, only losing and regaining the focus (inactive, resumed). Whether
it does now that Dart is back on the window's thread has not been checked. The
Windows runner says it either way (`SeenWatch`, `rift/window_seen`). It reports
minimised, hidden or on another virtual desktop, and covered: a window of
another app is above Rift in the order windows are drawn and covers all of Rift
that is on screen. That is usually the foreground window, but not always: a
borderless game over Rift on one monitor still covers it while a browser on the
other has the focus, so every window above Rift is asked (Nov 29). The desktop,
a click-through or see-through overlay and a cloaked window cover nothing. It looks again when
the foreground changes, when any window finishes moving or sizing or is
minimised or restored (WinEvent hooks), when Rift's own window moves, shows,
hides or changes place in that order, and once a second while another app is in
front or Rift cannot be seen. A game going fullscreen after it took the
foreground is caught by that last check. Rift partly covered, or beside a
fullscreen window on another monitor, keeps its pictures. So does a phone's
floating window. The Mac runner says it from the window's occlusion state,
which macOS keeps itself: minimised, hidden, closed, on another Space, or
wholly covered (`RiftWindowSeen.m`; minimised and hidden driven on a Mac mini
Dec 1 2026, another Space and a covering window not yet).

Measured Oct 26 2026 on a laptop's Windows (Core i7-12700H, Iris Xe), watching
a CS2 share at 1080p60 in H264, in % of one core, with frames drawn a second
(the performance kit's results, on the `watch-draw` branch):

| | Before | After |
|---|---|---|
| Watching, in front | 117%, 52 | 121%, 52 |
| Minimised | 122%, 59 | 13%, 5 |
| Behind a maximised window | 105%, 47 | 13%, 5 |
| Behind a stand-in game in a maximised terminal | 116–118% | 19–20% |

In the call and not watching it was 8%, and 3 frames a second. Beside the
stand-in game, its frames taking over 1.5 times its fastest went from
1.57–1.70% to 0.22–0.28%. With Rift closed it was 0.07–0.09%. Received data
fell to about 25 kbit/s, the call's voices. The picture was back 97–186 ms after
Rift could be seen, in nine restores, uncovers and shows from hidden after
13–35 s away, and about 0.2 s after 6 minutes minimised. Seven Alt+Tabs in a
row each switched it. The sharer leaving and rejoining within 30 s while Rift
was minimised left it at 4 frames a second and about 20 kbit/s, against 38 and
3.5–4 Mbit/s before patch 5, and the picture was back 255 ms after a restore.
Not yet measured on a phone, where the background is paused.

The stats stop with the picture. The call's connection line (`VoiceStatsCubit`)
asked WebRTC for its stats every second and redrew the window on each new ping,
and a watched stream's (`StreamStatsPoller`) did the same, whether or not
anybody could see Rift. Since Nov 25 2026 neither polls while nobody can, and
the stream's polls only while its stats card is open or the sharer has not said
what it sends. Their part of the 3 frames a second above has not been measured.

**On Linux, X11 has the lifecycle, and Wayland the runner.** Under X11 GTK
reports a window minimised or hidden by Rift itself (the title bar's close, to
the tray), and Flutter's Linux embedder turns that into `hidden`. Measured Oct
26 2026 on the same laptop under X11, watching a 1080p60 H264 share: 52% of a
core in front, 9% minimised and 10% hidden to the tray, against 27% minimised
before (the decoder alone, since GTK stops drawing a minimised X11 window). The
picture was back on restore and on a second launch showing the hidden window. A
window unmapped by another program is not reported, and a covered X11 window
is still asked for frames, so covered is not detected there.

Under Wayland GTK 3 never hears minimised: xdg-shell has no such state, and the
suspended state GNOME sends instead is one GTK 3 does not read, so the
lifecycle stayed resumed and Rift went on receiving, decoding and drawing the
stream. The runner tells Dart instead, on the channel Windows uses
(`seen_watch.cc`), from what the compositor does: GNOME stops answering a
window's frame requests while it is minimised or wholly covered. The runner
asks for a frame on Rift's surface twice a second, repainting a pixel so that
an idle Rift commits one to carry the request; one unanswered for 1.5 s means
nobody can see Rift, and two answered close together that it can again (GNOME
lets a single frame through a few seconds after hiding a window). GTK's own
frame clock is no use for this: a window drawn with OpenGL, as Flutter's is,
ticks on at full rate while minimised. Measured Oct 26 2026 under GNOME 50 on
Wayland, the same share: 40–55% in front, about 10% minimised from Rift's own
button, 15% wholly covered by a maximised window and 8% in the tray, with the
decoder stopped in each; the picture was back on every restore. Other
compositors, another workspace and GNOME's own minimise keys were not tried.

**Animations stop too.** `AppSeenListener` puts the app under a `TickerMode`
that is off while nobody can see Rift, so nothing animates for nobody: a frame
of any animation redraws the whole window, and while minimised or covered on
Windows, or in the tray on Linux, those frames go on. The loops step on a
`Timer` instead of animating (`LoadingDots`, the sound share's bars), and stop
under the same `TickerMode`. Measured Nov 15 2026 on the laptop's Linux release
build, Wayland, started in the tray with dots of the old, animated kind on
screen: 6.5% of a core before, 0.1% with `TickerMode`. Minimised under X11 it
was 0% either way, since GTK stops drawing a minimised X11 window. On screen
the dots cost 16.9% animated and 4.2% stepped. Not yet measured on Windows.

## How Windows captures a screen — [Implemented October 2026]

An H264 share with the GPU capture switch on, to NVENC or Quick Sync, now captures with
Rift's own Windows Graphics Capture session instead, on the encoder's GPU, so the picture
stays on the GPU (`capture_wgc.rs`, `docs/gpu-codecs/STEP1_WINDOWS.md`, since Nov 1
2026). AMF ran on an RX 9070 XT Nov 2–3 and passed, at about a fifth
of NVENC's cost to a game (`docs/gpu-codecs/STEP1_AMD.md`), and takes it too since Nov 4.
H265 and H264 High from AMF were shared through it on Nov 8 2026, a window and CS2's
(`docs/gpu-codecs/STEP4_AMD_WINDOWS.md`).
Until then it needed `RIFT_FFENC_AMF_TEXTURES=1`, held back by a late viewer's 3.5 s on it,
which was the viewer's wait (*Starting to watch through the call*). Everything else stays
as below, and Rift's session falls back to it. Verified Nov 1 with a test program on
NVENC: real shares with a viewer, the shared window closed 20 times (10
closed, 10 killed) with no crash or hang, and known colours within 0.5 of a level of
BT.601 limited. Driven in the app Nov 1–2 on NVENC (`TESTING.md`), CS2 among it. Quick Sync so far in ffenc's own test (`test_windows.sh`) and one bench
share with a viewer (58.3 fps decoded). A picture that fails to draw sends the last one again,
and is itself tried again on the encoder's next tick unless a newer one comes first, so a still
screen's last change still arrives (`RIFT_FFENC_SENT_LAST`, Nov 19; the encoder worker's tests);
a second of them in a row, or the GPU gone, ends the encoder and the share goes on as VP9
(`live_wgc_failing_gpu_moves_to_vp9`), found within a tick even while no new picture
comes; a removed device hands the share to libwebrtc's capturer at once. A share also
leaves Rift's session when its feed reads memory: a move to VP9, or an encoder that opened
without the share's device. It then keeps the device, and comes back to a new session on
it as soon as the feed takes the GPU's pictures again, as when the codec moves back to
H265 or H264, whose new encoder opens on that device; libwebrtc's capturer closes first.
Only that hand-over comes back: a removed device, sessions that gave nothing, or a share
started in VP9 stay on libwebrtc's capturer to the end. Before Nov 8 2026 none came back,
and a share moved H265 → VP9 → H265 went on with its pictures through memory, scaled on
the CPU, and the rate gate left out 38 to 45 pictures in every 5 s where a fresh share left
out 1 to 22 (`STEP4_AMD_WINDOWS.md`, oddity 1). `live_wgc_share_comes_back_from_vp9` checks
it: one device, two sessions, and both H265 encoders handed the GPU's pictures (verified
Nov 8 2026 on AMF, against a local LiveKit). Driven in the app the same evening on AMF: back
on Rift's session 40 ms after the move to H265, then 0 to 15 left out every 5 s against 1 to
12 at a fresh share, and 0 to 17 after a web viewer's step down to H264 and the climb back. A session that gives no picture for 2 s is
replaced by a new one on the same source, and again every 2 s while the new ones give
nothing; after five, the share goes to libwebrtc's capturer and stays H264 on the same
track (after one, 4 s, for a share that has had no picture yet, which would otherwise
give up waiting for one at 10 s). A hand-over after a game swapped its window goes on
with the window followed to, and a new window that will not open at once is tried again. A driver reset leaves Windows' session giving nothing, with no error, and the
viewer froze on the last picture for good; a capturer started a few seconds into the
reset fails at once, which is why the share waits out five. On a real reset (`dxcap
-forcetdr`, Nov 2) the pictures came back from the third new session, 6.6 s after they
stopped. On NVENC a still source rarely trips this, since Windows also sends a picture
whenever the screen around it is drawn. On AMD a still window does, a new session every 2 to
3 s, with no picture lost at any (`STEP1_AMD.md`; again in H265 Nov 8 2026, 14 and 17 new
sessions in about 35 s still). A game in exclusive full screen draws past the compositor,
so a **window** share of it gets each new session's first picture and nothing more:
viewers see one picture every 2 s (from the review of a friend's RDR2 share, Nov 18 2026).
From the third new session of a run, about 6 s, Rift looks at the shared window: in front
and filling its screen, and either Windows saying a Direct3D program has the screen to
itself or a game holding the mouse (which only shows on a desktop of more than one
screen). The first look of each run is logged with what it found. Three looks in a row
that find a game, about 10 s, tell the sharer once a share that viewers see a still and to
set the game to borderless or share the screen. The notice waits until Rift can be seen,
since the game covers it when this is found. A still window goes quiet the same way, so
the quiet alone is not enough, and a game loading a level draws nothing for a few seconds,
so one look is not either. The share does not move to the screen by itself: a window was
chosen, and the screen shows whatever is in front after an Alt+Tab.
Not yet run against a real exclusive-full-screen game. The switch is *Capture the screen on the
GPU* in settings, shown on every Windows build: off, the next share never reaches Rift's
session, nor opens its device, and goes as below.

libwebrtc captures a Windows screen or window with Windows Graphics Capture,
and Windows draws a yellow border round whatever is captured that way. From
build 20348, in practice Windows 11, an app may turn the border off, and
libwebrtc does. Windows 10 has no such option and no setting for it.

So on Windows 10 a **screen** is captured with DXGI desktop duplication
instead, falling back to GDI, neither of which draws a border
(`sources::options`, asked for Oct 24 2026 by a friend on Windows 10). Rift
asks Windows whether `GraphicsCaptureSession.IsBorderRequired` exists rather
than reading a build number. DXGI leaves the cursor out of its frames, so the
LiveKit fork draws it in (`set_wgc_screen_capturer`, `RIFT.md` there). A
screen's id differs between the two, so the list, its thumbnails and the
share all take their options from the same place.

libwebrtc's DXGI capturer brings each picture to memory: a copy to a staging
texture, a wait for the GPU, a copy out, a conversion on the CPU and an upload
again, on the share's capture thread at every tick. Beside RDR2 a friend's
whole-screen share on Windows 10 reached its viewer at 1–18 fps, while his
window share of another game, on Rift's own session, held 60 (Nov 18 2026). So
since Nov 18 a Windows 10 screen whose share Rift's session would take
(above) is duplicated by Rift itself, on the encoder's device, and its
pictures stay on the GPU (`capture_wgc/dxgi.rs`): each new desktop image is
copied out of the duplication at once, as Sunshine and OBS do, and the cursor
drawn into the copy, so Auto, Show and Hide work as on Rift's session. A duplication Windows takes back, at a mode change, a game
going full screen, a UAC prompt or the lock screen, is made again every 100 ms
until it comes, and the share holds its last picture meanwhile. One that
cannot be made again (the screen went, or turned) hands the share to
libwebrtc's capturer at once; until Nov 28 2026 it froze for about 12 s of
new duplications first, and one with no picture yet failed the share. The
share's first duplication is tried for half a second while it is refused for
now, as it is while a thumbnail from the share dialog still holds the outputs. An output can
be duplicated once per process, and libwebrtc's DXGI capturer holds every
output while it lives, so the one the share found its source with goes first;
a share dialog opened during the share may list that screen through GDI, or
not at all. The screen has to be on the encoder's GPU: a laptop whose screen
hangs off its integrated GPU while NVENC is on the other, a turned screen, or
a basic display driver's duplication in memory, goes to libwebrtc's capturer
as before. An HDR desktop stays here since Nov 22 (below). `RIFT_SCREENS_ON_DXGI=1` takes screens this
way on Windows 11 too, to try it there. Passed Nov 19 2026 on Windows 11 and
Windows 10 in a VM with an RTX 3070 Ti, a viewer on Linux.

The cursor was first drawn by GDI (`DrawIconEx`) into the copy, which had to
wait for the GPU to finish with it: 8–15 ms a picture on a still Windows 10
desktop, and beside Heaven running uncapped 33–47 ms, which held the share to
21 fps while the pointer was over the desktop (Nov 19 2026). So its shape is
taken only when it changes, into two small textures, and drawn on the GPU
(`capture_wgc/cursor.rs`, `cursor_shape.rs`). The shape is the one the
duplication hands over with a frame (`GetFramePointerShape`), as Windows draws
it. Read through GDI (`GetIconInfo`) at first, it was an animated cursor's first
frame at the base 32 pixels, so a busy cursor stood still, and a pointer enlarged
in Windows' settings showed at normal size. A new pointer scheme or size,
which keeps the cursor's handle, went unseen until the cursor changed. Each
shape handed over, an animated cursor's every frame among them, makes a new
picture. Of the two textures, one is drawn with straight alpha,
and one, white where the cursor inverts what is under it (the text cursor), drawn
with a blend that turns the screen inside out, as Sunshine draws them. The
cursor's draw puts the default blend back after: left inverting, it once turned
every picture grey. A draw of 2 ms or more is still logged (`capture: drawing
the cursor took up to`).

The cursor is drawn on the duplication's thread, and the encoder's conversion
into NV12 (`d3d11_nv12.c`) runs on the encoder's, both on the device's one
immediate context; an HDR screen's picture brought down to SDR (`hdr.rs`) is a
third. The device's lock makes each call alone safe, not a run of them, and
until Nov 28 2026 the conversion set its states and drew without holding it. A
cursor drawn in between unbound the picture it was reading, and that picture
went out black, or grey when it fell between the luma and the chroma: a
friend's whole-screen share flashed both at its viewer while he switched
windows (Nov 27 2026). Now the conversion holds the lock from its first state
to its flush, and sets every state it draws with. In the Windows 11 VM taking
screens the Windows 10 way (`RIFT_SCREENS_ON_DXGI=1`), with Heaven running and
the pointer circling (`live_dxgi_moving_cursor_leaves_every_picture_whole`),
beta.9's DLL sent 10 black and 7 grey pictures of 1,776 in 30 s, and the fixed
one none of 1,793 in 30 s and of 3,585 in 60 s, at 60 fps, the cursor drawn
about twice a picture (Nov 28 2026). In the Windows 10 VM, on Windows 10's own
duplication, beta.9's DLL sent 12 black and 56 grey of 1,800 in 30 s and the
fixed one none of 3,593 in 60 s (Nov 28 2026). Verified Nov 19 2026 in the Windows 10 VM beside
Heaven: 57–60 fps with the pointer on the desktop, draws under 2 ms. Verified
again with the shape from DXGI on Nov 20 2026, in the same VM: the busy cursor turned, a
144-pixel pointer was drawn at that size, an inverting one inverted, and the
share held 60 fps beside Heaven.

**An HDR screen.** With HDR on, Windows keeps the desktop in 16-bit floating
point (scRGB: linear, 1.0 at 80 nits), an ordinary window's white raised to
the SDR brightness set in Windows' display settings and a game's highlights
above it. Both of Rift's captures asked Windows for eight bits, and Windows'
copy was wrong both ways: Windows Graphics Capture cut everything above white
off, so an HDR game's sky and lights were blown out, and DXGI's duplication
left the SDR brightness out, so a whole screen came out dark (owner's AMD PC,
Nov 22 2026; Discord showed the same game as SDR). So on an HDR screen both
ask for the 16-bit picture, and `capture_wgc/hdr.rs` draws it into an
eight-bit copy on the GPU before anything else sees it: the SDR white becomes
white, and what is brighter is rolled off by BT.2390's curve on the brightest
channel, from the screen's peak down to that white, instead of cut. The curve
is OBS's (`maxRGB_eetf_linear_to_linear` in `libobs/data/color.effect`); OBS's
own HDR capture into SDR uses a plain Reinhard curve that takes white to about
half, and Sunshine's clips as Windows does. The white comes from Windows'
display configuration (`DISPLAYCONFIG_SDR_WHITE_LEVEL`), the peak and whether
the screen is in HDR from DXGI (`IDXGIOutput6::GetDesc1`). What comes out is
what an SDR screen gives, so the cursor, the copies and the encoder's
conversion go on as before. A duplication asks with `DuplicateOutput1`;
turning HDR on or off takes it back, and it is made again in the other format.
A Windows Graphics Capture session reads its screen's light every 2 s, a
window's screen too since a window moves, and its frame pool takes the other
format on the next picture. The SDR slider moved mid-share is read in the same
2 s. Libwebrtc's capturer, behind VP9 and the CPU encoders, still makes
Windows' eight-bit copy.

Verified Nov 22 2026. A GPU test (`live_hdr_*` in `hdr.rs`) draws known values
and reads them back: byte for byte the same on an RX 9070 XT and an RTX 3070 Ti
(white at 240 nits and peak 1000: a tenth of white 89, as on SDR; white 232;
twice white 252; the peak 255; a bright red keeps its hue). On the owner's PC
(RX 9070 XT, AMF, Windows 11, a 400-nit screen with SDR white at 80), Warzone in
HDR shared as a window and as the whole screen on DXGI, beside a build of the
code before: the owner found the colours much better, not blown out, and
better than Discord's. In the Windows 10 VM (RTX 3070 Ti, NVENC, 2560×1440,
peak 400): a window of known sRGB patches came to a Linux viewer the same with
HDR on as off, every grey from 32 to 224 and each colour within 2 levels,
white 247 against 255 (white at 240 nits) and 240 at a white of 160. HDR off
and on mid-share, on DXGI and on a window, and the slider moved, each followed
within 2 s with no warning; the cursor drawn as before. Beside Heaven uncapped
on the same GPU, HDR cost 40–42 pictures a second against SDR's 44, 15–17 left
out in 3,000 against 9, and NVENC's send 1–2 ms more (21.6–23.1 ms against
20.7): the 16-bit picture is twice the bytes to copy. Not checked: a real HDR
game on NVIDIA, Windows 11 on NVIDIA, and a screen with SDR white above its peak.

libwebrtc's DXGI capturer asks for a new picture without waiting, and hands
over its last one whenever the screen drew nothing new since, marked
unchanged. Each was converted and encoded all the same, so a still desktop
shared at 60 fps cost 60 conversions and encodes a second. Since Nov 19 the
ones it marks unchanged are left out (`capture::StillScreen`), and the last
picture is sent again on the clock a Wayland share keeps (`still.rs`): every
100 ms for 2 s after a change, then once a second. A moved cursor is a
change. Measured Nov 19 2026 in the Windows 11 VM with
`RIFT_SCREENS_ON_DXGI=1` (`live_a_still_dxgi_screen_is_sent_once_a_second`):
of 152 captures in 5 s at 30 fps, 131 were unchanged; 20 pictures were
encoded instead of 150, and the viewer got 5 in the 6 s after the first 3.
Still not fixed: with the share's rate at the screen's, a tick can fall
between two of the screen's pictures and the next one gets two, of which only
the newer is sent. That needs a wait in `AcquireNextFrame`, inside libwebrtc.

A **window** keeps Windows Graphics Capture, and on Windows 10 its border.
The only borderless way to capture one there is GDI, which is slow and shows
most games black.

**The cursor in a game.** A game steered by the mouse locks it inside its own
window (`ClipCursor`) and hides it there. Nobody sees it on the screen, but a
capture of the whole screen draws the cursor anyway, wherever the game holds
it: a friend's stream of a shooter showed a still arrow in the middle of the
picture (Nov 14 2026). A share of the game's window did not. The share
dialog's *Cursor* row (Advanced) is Auto, Show or Hide, and Auto, the default,
leaves the cursor out of a Windows whole-screen share while the mouse is
clipped to inside the window in front (`game_mouse.rs`, looked at four times
a second). It comes back once the game lets go: Alt+Tab, or a menu that frees
the mouse. Rift's own session turns `IsCursorCaptureEnabled` off and on as it
runs; libwebrtc's capturer takes the cursor only as it opens, so another opens
on the same screen at each change. Elsewhere Auto shows the cursor. A game filling
the only screen clips the mouse to its window, which is the whole desktop, and that
reads as no clip at all. So Rift's session also leaves the cursor out while it is
hidden over a window that fills its screen, taskbar and all (Nov 19 2026, from a
review of a friend's RDR2 share). A hidden cursor is on nobody's screen, and
libwebrtc's capturer and Rift's DXGI one leave it out already. Not any hidden
cursor: Windows hides it while you type, and the share would follow every pause.
Proved on Windows with CS2, which clips the mouse to a point (Nov 15 2026,
`TESTING.md`); the hidden-cursor rule is not yet tried with a game.

## Which sound goes with a shared window — [Implemented October 2026]

Windows records a window's sound by its process. Linux has no such tie: a
window is the desktop's, a sound is a PulseAudio stream. So a window share on
Linux finds the window's app, guesses its stream (`ShareSoundMatch`: the
window's process or one it started, then the app's id word by word, then a
player naming its track in the title), and asks the user to confirm in a popup
after the window is picked. The popup can **remember** the answer per app, and
since Nov 6 2026 it opens on every window share, starting on the remembered
sound while that app is playing (`ShareSoundMatch.preselect`): before, a
remembered sound went out without asking, and choosing again took a box in the
share dialog. No good guess means every app but Rift, which still carries the
window's sound.

The stream picked stands for its app. An app plays in as many streams as it
likes — a player may open one per track, a loop of `paplay` a new process per
sound — so the share records every stream of the picked one's program (its
binary and app name), as they come and go (`linux_app.rs`, on the same follower
as every app but Rift). The share is handed the entry as the dialog showed
it, since the stream picked may have ended before the share begins — the
desktop's own picker alone outlasts a short sound. Two copies of one program
playing are both heard. A sound share ends once the program has played nothing
for 10 s and no process runs it — the one picked, or any running the same
executable (PulseAudio names a program by its executable file, which the
kernel's name for the process need not be: `python3` runs `python3.14`); a
paused player keeps it up. So a program run by a common interpreter counts as
running while anything else runs that interpreter. Before Nov 16 2026 the share recorded the one
stream picked and went silent at the app's next.

A paused player closes its stream, so a list of streams alone left it out
until it played again. Rift keeps the programs it has listed playing (the
newest few dozen, saved with the settings, `ScreenShareSources.noteHeard`),
and the list adds those running but quiet, marked "not playing now"
(`linux_app::quiet`, running as above). Picked,
the share waits for its sound, and a window's remembered or guessed sound
finds it too. A program never heard while Rift listed sound cannot be
offered: nothing on Linux says which programs might play.

Finding the app is where the platforms differ. X11 says it outright
(`_NET_WM_PID`, `WM_CLASS`), so the window is picked in Rift's own dialog.
Under Wayland the ScreenCast portal tells an app nothing about the window
picked, and libwebrtc runs that portal itself. On **GNOME and KDE** Rift runs
the picker first, asking for the pick to be kept (`persist_mode` 2): the
desktop then saves the window's app id and title in the PermissionStore under
the pick's restore token, Rift reads them, and libwebrtc is handed the token
(`select_restore_token`, a patch in our LiveKit fork) and opens the same
window with no second picker. GNOME saves a D-Bus structure; KDE saves a Qt
`QDataStream` (`KdeSavedPick`). GNOME deletes the saved pick once it is used
and KDE keeps it, so Rift deletes it after every share. Both ask as the same
app: GTK registers the app's own connection with the portal, so Rift's picker
registers its connection too, or the pick is saved for an unnamed app that
libwebrtc's request cannot see. Other Wayland desktops save nothing by
default; there the app picks the sound in the share dialog's Advanced page.

The picker is the desktop's window, so it does not hold Rift's Share button
down as Rift's own dialogs do, and it may go away without answering. A second
press of Share therefore takes over: it closes the first picker
(`org.freedesktop.portal.Request.Close`) and that attempt ends (`ShareAttempt`).
Rift gives up on a picker nobody answers after 10 minutes and closes it (Dart's
window picker, and the screen picker Rust opens, as a stop does), and the share
is off. A press
does nothing while a share is starting or stopping, and a start that arrives
while a share runs leaves it alone. Before this, an attempt left waiting came
back after a newer share had started, opened the sound popup over it, and its
refusal marked the running share as failed: the bar offered Share screen again,
nothing could stop the share, and it went on sending past Leave. If Rust still
refuses a start as already sharing, the app shows that share as running, so
Stop reaches it.

## A Mac share's sound — [Driven on a Mac Dec 1 2026, libwebrtc's VP9 capture]

A Mac picks what to share in Apple's picker, so Rift never knows the window's
process the way Windows does, and lists nothing to pick a sound from. It does
not need to: the picker hands back an `SCContentFilter`, and ScreenCaptureKit
records the sound of a filter as well as its picture, per application. A
whole screen's filter carries every app's sound and a window's carries its
app's, from all of that app's windows (Apple's rule, WWDC 2022 *Take
ScreenCaptureKit to the next level*: audio is filtered by app, never by
window), which is what Windows does by process.

The picker is one for the whole app and tells every listener what was picked,
so the sound hears it beside whichever capture put the picker up, libwebrtc's
or Rift's own stream (`rust/src/sharing/audio/macos.m`). Before a share's
capture opens, new or switched to, the last pick is forgotten
(`audio::picking`); the share's selection takes the new one once the capture
has its first picture, which comes after the pick. The sound is then a second
ScreenCaptureKit stream on the same filter, audio only (its pictures 2×2 at
one a second and thrown away), asked for 48 kHz stereo and read in whatever
shape each block says it has (`macos_block.rs`). It asks macOS for nothing:
the picker's choice is the permission. `excludesCurrentProcessAudio` leaves
Rift out, so the call, the soundboard and the cues are never shared back into
the call, as Windows leaves Rift's process out.

A switch to new content restarts the sound on the new pick (every pick is a
new filter); a picker closed without a choice keeps the old one. The menu
bar's sharing item cannot change a running share's pick
(`allowsChangingSelectedContent` is off, since Dec 4 2026), so the sound and
the picture keep the same one. With no pick heard there is no sound, and the share says so.

Driven on a Mac mini on Dec 1 2026, watched from Linux, sharing in VP9
through libwebrtc's capture: a whole screen's sound arrived with no prompt
beyond the picker; with the Linux client talking, and Rift's cues playing,
nothing came back through the share; a window carried its own app's sound and
not another's; a switch moved the sound to the new app, and a picker closed
on a switch kept the old one; turning the sound off and on mid-share took the
track away and brought it back.

The second stream shows. macOS lists each stream an app runs in its menu
bar sharing item, so a share there is two entries: the picture, and a blank
one for the sound. Either can be stopped from there alone. Stopping the
picture's ends the share; the sound's ends it too (`share_sound_on_ended` in
`session.rs`), since that is the person ending the share and not a window
gone quiet. Left running, the share went on silent while Rift still showed
its sound on.

Not chosen: Core Audio process taps (macOS 14.2+). A tap needs a second
permission ("System Audio Recording"), a process to tap that the picker's
filter does not name before macOS 15.2, and misses an app that plays from a
helper process, as browsers do. The sound share (an app's sound with no
picture) has no pick to follow, so it is off on the Mac
(`HostPlatform.sharesSoundAlone`); its Mac shape would be Apple's picker in
application mode feeding the same stream.

## Encoding a share on the GPU — [Implemented October 2026]

LiveKit's Rust SDK has no hardware video encoder on Windows: every frame of a
share was encoded in software on the same CPU a game is using. So on Windows
Rift encodes H264 itself and hands LiveKit the finished frames on its
pre-encoded path (`rust/src/screenshare/encoder/`): through **FFmpeg's GPU
encoders**, NVENC on NVIDIA's GPUs, AMF on AMD's and Quick Sync on Intel's,
from the same library as Linux's VAAPI below, tried in that order. Where none
opens, the share goes out as VP9. **Media Foundation**, Windows' own way to
the same encoders, was Rift's first encoder there and then AMD's fallback,
and was dropped on Oct 28 2026: NVIDIA's encoder through it crashed a 120 fps
share twice in two runs, and it runs past WebRTC's
target whenever the target is below what the picture costs: on a laptop's
Iris Xe and RTX 3070 Ti the rate gate had to leave out 200 to 1000 pictures
while WebRTC's estimate climbed at the start of a share (Oct 9 2026), and a
friend's 120 fps share on a 4070 Ti Super collapsed. FFmpeg's NVENC and Quick
Sync, on the same laptop, followed a rate moved from 20 to 5 to 12 Mbps
within a few percent, with no keyframe at a move, and so did FFmpeg's AMF on
an RX 9070 XT (Oct 11 2026), which left the rate gate under half of
Media Foundation's work there and held 98 to 116 fps on an upload capped at 8
to 30 Mbit where Media Foundation fell to 75 to 106. A PC with Intel graphics
beside an NVIDIA or AMD card gets the card's encoder, as on Linux. With GPU
capture on, Windows Graphics Capture opens its device on that card's adapter
(`takes_textures`), so its pictures reach the encoder as D3D11 textures;
without it they come from memory, and the GPU the screen is on does not
matter. FFmpeg's AMF waits only for a picture on the GPU (`amfenc.c`), so one
from memory stayed inside until the next came, and a keystroke on a still
screen reached the viewer a picture late; the library now waits up to 20 ms
for it (`rift_ffenc_receive`, since Nov 28 2026, from reading FFmpeg; not yet
run on an AMD card). Measured Oct 5 2026 through Media Foundation at 60 fps: 52
to 67% of a core, against VP9's 186 to 196% (`TESTING.md`).

On Linux an NVIDIA GPU is driven through **FFmpeg's NVENC encoder**, as on
Windows, and the frames go out on the same pre-encoded path. LiveKit has an
NVENC encoder too, but it is built from NVIDIA's Video Codec SDK samples, which
are under NVIDIA's licence and not one the GPL client can carry, so Rift's
build leaves it out (it only goes in when CUDA's headers are found, and the
release build has none). FFmpeg's reaches NVENC through nv-codec-headers: NVIDIA's
MIT-licensed API header and FFmpeg's loader, with the driver's libraries opened
at run time, the way OBS and Sunshine use NVENC. Measured Oct 16 2026 on an
RTX 3070 Ti Laptop: a moving 960x1000 window at 60 fps on 14% of a core, and
at 120 fps on 25% with nothing dropped (`TESTING.md`). Until then Rift drove
NVENC on Linux through the `shiguredo_nvcodec` crate; one encoder library for
both systems put the Windows fixes on Linux too: the
moved bitrate without a keyframe, the picture NVENC holds above 60 fps, the
colour tag. NVIDIA's encoder library waits on its threads for ever when the
process exits with an encoder open, so the library closes any still open at
exit (`ffenc.c`).

Intel's and AMD's GPUs on Linux are driven through **FFmpeg's VAAPI encoder**,
on the same pre-encoded path. LiveKit has a VAAPI encoder too, but on an AMD
RX 9070 XT (Mesa 26.2, Oct 9 2026) it stalled the viewer for 2 to 6 s every
8 to 25 s and made 34 of 60 frames a second; Rift's FFmpeg on the same GPU
was decoded at 56 of 60 and 115 of 120, one dip in two minutes. FFmpeg cannot be linked beside libwebrtc, which carries Chromium's
FFmpeg under the same symbol names, so it is built into a library of its own
(`native/ffenc`): FFmpeg 9.0.2 with only its GPU encoders (`h264_nvenc`,
`hevc_nvenc`, `h264_vaapi` and `hevc_vaapi` on Linux; NVENC's, Quick Sync's
and AMF's H264 and H265 on Windows), the decoders a watched share needs, and
the filters VAAPI's DMA-BUF path uses, every FFmpeg symbol hidden, opened by the Rust crate at run time
(`encoder/ffmpeg.rs`), and the first that opens an encoder is the one used:
NVENC, then VAAPI's render nodes in order, an Intel or AMD card with a
display before the others (`gpu_choice::vaapi_order`, since Nov 28 2026; not
yet tried on a computer with two such cards). FFmpeg's VAAPI
encoder sends the bitrate to the GPU only with a keyframe, so the build patches
it to send WebRTC's every move with the next picture
(`third_party/ffmpeg/RIFT_PATCHES.md`); unpatched, an Intel GPU stayed at its
opening 8 Mbps while WebRTC asked for 2. It runs in variable bitrate capped at
the target, with the finest quantiser held at 18 as on Windows: in constant
bitrate Intel's GPU padded a still picture out to the full rate, and without
the floor it re-coded one at 4 Mbps of 20; a shared screen is mostly still.
FFmpeg's encoders, on both systems, say in the stream that its pictures are
BT.601 in limited range, which is how libyuv converts them (`ffenc.c`), so no
decoder guesses BT.709 for an HD picture and shifts its colours. NVENC comes first where both are
present. With neither, or without the library, H264 is not offered, and a
share asked for in H264 goes out as VP9.

A **Wayland share runs on Rift's own PipeWire stream** (`capture_pw.rs`, since
Oct 29 2026): the ScreenCast portal from Rust (ashpd),
the stream in the same FFmpeg library (`native/ffenc/pipewire.c`, from OBS
Studio's), and each picture handed to VAAPI as the compositor's DMA-BUF, never
coming to the CPU. Only a share whose encoder takes that DMA-BUF runs on this stream
(`takes_rifts_stream`): VP8, VP9 and an NVENC with no GL side go to libwebrtc's capturer, as with
the settings switch off, because on memory this stream stands still under a fullscreen window (below).
Except a VP8 or VP9 window on a screen NVIDIA's card draws alone, which comes here and reads
memory (Nov 2): libwebrtc's capturer reads GNOME's window DMA-BUFs with no wait on the
compositor, NVIDIA's driver does not make it wait, and the viewer saw black bands where the
window was not yet drawn (`STEP2_NVIDIA.md`, *A window in VP9*). Verified Nov 3 with two
clients: no band, and the window kept moving made fullscreen.
The cost is capture at about 12% of a core against 5%, beside VP9's own encoding at about 50%, and
no paused notice for a minimised window. A share whose GPU encoder fails partway goes out as VP9
and stays on the stream, on memory buffers, which it switches to whenever the feed changes. Both kinds are offered blue first
(BGRx, BGRA) and red first (RGBx, RGBA): some wlroots compositors share memory
only red first, and offered only the other order they could not share at all
(`ByteOrder`, which picks libyuv's conversion; Oct 30). Under Wayland VAAPI is tried before
NVENC for this reason, except on a **screen NVIDIA's card draws alone**: a card from NVIDIA
with a display connected and no Intel or AMD card with one (`gpu_choice.rs`). There NVENC comes
first and takes the DMA-BUF too (`native/ffenc/nvenc_gl.c`): imported into EGL, drawn
as NV12 by one GL shader pass, and copied by CUDA into NVENC's frame, on the worker's own
thread, with the compositor's explicit sync waited for on PipeWire's. A DMA-BUF that has
imported before and fails once goes out as the picture before it, and is tried again a tick
later, as on Windows (`test_nvenc_dmabuf.c`, *passing*, Nov 19). Proved Oct 30 on an
RTX 3070 Ti, GNOME 50, with `test_nvenc_dmabuf.c` and a live share: 60 s of the whole screen
flipping between two grays gave no torn or stale picture (`STEP2_NVIDIA.md`, *Sync*), with
the sync timeline and without it, the GPU idle and full. While a fullscreen window fills that
screen GNOME sends a memory stream nothing, so a share there opens on DMA-BUFs (`first_buffers`).
Intel's screen is nearly the same (Oct 31): about one memory picture a second, enough for a VAAPI
share begun over such a window to learn its size and move to DMA-BUFs, not enough to watch, which is
why VP9 left the stream the same day: it stood still there and keeps going on libwebrtc's capturer.
A VP9 share falling back from a failed GPU encoder would still stand still under such a window. GNOME sends
that stream only on whole refreshes, and skips any refresh sooner than its cap allows, waiting for
the next: at most 60 on a 165 Hz screen gave every third, 55 fps, and at most 120 every second,
82 fps; asked for more, it clamps the cap to the screen's refresh, where a refresh that comes a
little early is skipped too (about 100 fps at 120). So Rift asks for twice the share's rate and
one more (121 at 60), and paces what comes itself, as on Windows (`pacer.rs`): a picture that
comes too early is held until it is due, or replaced by a newer one, never dropped, since a screen
that then stood still would show the one before. A screen faster than that cap gives at least half
of it, more than the share needs, and the compositor records no more than about the cap whatever
the screen (a 30 fps share of a 480 Hz screen would otherwise be 480 recordings a second). A screen
no faster has the cap cut to its refresh, even one at twice the rate exactly, and then Rift asks for
none (`maxFramerate` 0/1, which mutter takes as no cap at all), so 120 on the 165 Hz screen is
uncapped. Measured Nov 3 on the 165 Hz screen, NVENC
from NVIDIA's: the whole screen at 115–119 fps at 120 and 60 at 60, a 60 fps picture at 60, a
window at 60 (55, 54 and 46 asked for the rate, Oct 31). The gaps, by
`live_pw_stream_is_paced_to_the_rate` the same day: at 60, nine in ten within 16.6–16.7 ms; at 120,
the average right (589 pictures in 5 s) but nine in ten between 5.9 and 12.2 ms, one refresh or two,
since 165 does not divide into 120 and no pacing makes a picture between refreshes. KDE (Plasma 6.6.4
in the VM, a 75 Hz screen, Nov 3) keeps caps of 41 and 61, paced to 20 and 30 (101 and 151 in 5 s),
cuts one of 121 to its 74 and then takes none, paced to 60 (301), nine in ten within 0.8 ms of the
interval. What it costs (Nov 3, release builds, NVENC, a 165 fps picture on the screen, 3 × 20 s):
at 60, gnome-shell 26% of a core with the cap of 121 (about 81 recordings a second), 28–29% with no
cap (about 127) and 15–22% before (55), Rift 16% in each, and the GPU kept its full clock where
before it fell to about 400 MHz, NVENC's send then taking 9.8 ms a picture against 4.0; at 120,
gnome-shell 30–31% against 27–28%, Rift 23–24% against 18–19%, for 117 pictures a second against
82. Those runs had RustDesk recording the screen as well, a second screencast that more than doubles
gnome-shell's share and keeps NVIDIA's clock up: on Intel's screen at 120 (Hybrid, gears on the
screen, the same day) gnome-shell was 28–30% with it and 14% without, Rift 17% and 15%, NVIDIA's
card 39 W and 16–24 W, the share 120 a second either way. So the NVIDIA figures above are high
by RustDesk's part, and the full clock may be its. If the GL
side does not open, NVENC takes memory as before. A window keeps Dart's pick (no second picker); a screen
is picked in the portal, and the first-picture limit starts once it answers. If
Rift's stream then fails to open, libwebrtc's capturer puts the picker up again,
and the limit waits for that answer too (Nov 19; not driven, as nothing here makes
the stream fail after a pick). A
lent buffer keeps its own fds and mapping until Rust lets it go, since PipeWire
frees a stream's buffers on every renegotiation (a crash before that, Oct 29).
When the library, the portal or the stream refuses, libwebrtc's capturer runs
as before. So it does when the person turns off *Capture the screen on the GPU* in settings,
from the next share (`ScreenShareConfig.gpu_capture`), for someone whose machine misbehaves. Rift's portal connection registers as `com.codingfries.rift`, the id
GTK and Dart's picker use: unnamed, GNOME could not find the window Dart's
picker saved, and showed its picker a second time. The restore asks for the
pick to be kept while Rift runs (`persist_mode` 1), as libwebrtc's capturer
does: KDE ignores a restore asked not to persist and shows its picker again
(found Oct 30 in the KDE VM). GNOME closes the portal
session when a shared window closes and only pauses the stream, so the
session's `Closed` ends the share, as libwebrtc's capturer does; a minimised
window it keeps streaming live, so nothing shows paused there. A pause is
told to viewers only once it has lasted a second, and through one task, so the
last word sent is the last one said: PipeWire pauses the stream for each
renegotiation too (about 20 ms on GNOME), and each one flashed "Paused" on
viewers' tiles, or left it there when the two words crossed (found Oct 30 by
the branch's review). A window's
memory picture is cropped, and goes to libyuv in whole rows. A compositor
sends a picture only when the window changes, where libwebrtc's capturer hands
over its last one on every tick: KDE drew a fully covered window once and then
nothing, and that one picture, which says the size the feed is made for, came
before the feed and was dropped, so the viewer saw LiveKit's black keepalive
(found Oct 30 in the KDE VM). So the last memory picture is kept, sent once the
feed is there, and sent again while nothing new comes, so a joining viewer's
keyframe has a picture to come from: every 100 ms for the first 2 s, then once
a second, the back-off libwebrtc's own still-screen mode makes (Oct 30), so a
still window is not encoded ten times a second. A viewer who joins a picture
still for longer waits up to a second for it. A DMA-BUF's is repeated by the
GPU encoder itself, and so is a memory picture that reaches it already the
encoded size, which is never converted to keep: the encoder's thread keeps the
NV12 it was given and encodes it again on a keyframe request and once a second
(NVENC takes every picture this way; found Oct 30 by the branch's review).
The newest picture of either kind is kept until a GPU feed has taken it, and
offered again every 100 ms until one does: the rate gate can leave it out,
and a new encoder or track (a republish, a move to another room) has not had
it, and on a still screen nothing newer comes to take its place. The stream
lets Rust hold four pictures, and one that comes while Rust holds them waits
in the stream until Rust lets one go: handed back unseen, as OBS's rule had
it, a still screen's last change never reached the viewer (Oct 30).
A GPU feed that has taken it is asked on each of those ticks whether its encoder
failed, as on Windows. Before, only a new picture asked: an encoder that failed
repeating a still screen's picture left the share frozen until the screen
changed, and it never moved to VP9. Since Nov 19 2026 it moves 1.1 s after
(`live_gpu_encoder_failing_on_a_still_screen_moves_to_vp9`, Intel VAAPI on
GNOME 50; with the fix taken out, still not moved after 10 s).
Proved Oct 29 by
the live share tests on GNOME 50 (Iris Xe): 1080p, a resize, a late joiner,
encoder failure to VP9 and no GPU; and in the app (the measurement and
what was driven are in `TESTING.md`).

- **H264 and AV1 are only ever encoded by the GPU or the OS, never by Rift.**
  The reason is patents: H264 is licensed through a pool the GPU makers belong
  to, so Rift never encodes H264 on the CPU (the FFmpeg it builds has only
  the encoders that drive a GPU's). The code is still shipped: both libwebrtc
  builds in a desktop app, Flutter's and the Rust SDK's, contain OpenH264's
  encoder and FFmpeg's H264 decoder (found Nov 13 in the Linux bundle; Windows
  not checked). Only a libwebrtc built without H264 would leave them out.
  VP8 and VP9 are royalty-free
  and stay as CPU codecs. Without a hardware encoder, or if one fails mid-share,
  the share goes out as VP9 and the user is told.
- **Auto, the default, picks the codec and the bitrate** (`ShareEncoding`):
  H264 where the GPU encodes it, VP9 where it does not or where sharpness was
  asked for, since it keeps text crisper at the same rate. The bitrate cap
  follows the picture's size and rate and the codec, with no ceiling of its
  own because it is only a cap (2K at 120 fps in H264 asks for 34 Mbps). The
  server's share limit holds it, like a chosen one, which can be up to 100.
  Either can still be picked by hand under the dialog's advanced settings.
  The codec can also be changed while sharing, from the menu by the share's
  button (`update_screenshare`). A track's codec is fixed when it is
  published, so this publishes a new track and viewers see the picture blink,
  where a new size or rate on the GPU keeps the track. The capture carries
  on, since both CPU and GPU encoders take its pictures, so the desktop's
  picker is not asked again. The old GPU encoder closes before the new one
  opens, on a new size as on a new track, so a card at its limit of encoder
  sessions does not refuse the new one. Until Nov 19 2026 a new track's opened
  first (`live_gpu_codec_change_closes_the_old_encoder_first`: two open at once
  without the fix, one with it, H264 to H265 on Intel VAAPI).
- **Auto never drops to VP8 under load.** VP8 is the lighter codec only on an
  idle machine; on a busy one its encoder threads fight over the cores.
  Measured Oct 5 2026 on Linux (`bench_test.rs`, a moving 960x1000 window at
  60 fps): idle, VP8 took 43% of a core and VP9 67%; with every core busy,
  VP8 fell to 20 fps at 44 ms a frame while VP9 held 59 fps at 15 ms; pinned
  to one core, VP8 managed 4 fps. Under CPU pressure WebRTC already lowers
  the size or the rate, as the priority says.
- **120 fps is offered up to 2K, whatever encodes it**
  (`ScreenShareSettings.frameRatesAt`). WebRTC stops at 120, so there is no
  144. 4K at 120 is past what most viewers' hardware decoders take (H264's
  level 5.2 ends near 4K60), so it is never offered. A picture too big for
  120 goes out at 60, and the choice is kept for a smaller one. Whether the
  sharer's computer keeps up is the sharer's call. Measured Oct 6 2026
  (`bench_test.rs`, a moving window over X11, on a 20-thread laptop CPU):
  at 1920x1080 VP9 sent 119.8 fps at 147% of a core, 3.7 ms a frame; at
  2560x1440 VP9 sent 105 fps at 268%, 7.8 ms a frame against the 8.3 that
  120 allows, and the GPU's H264 112 fps at 86%. At 2K neither encoder was
  the limit: grabbing a window that size over X11 takes 7 to 9 ms. On
  Windows a share asks not to be power-throttled while it runs
  (`capture.rs`): Windows 11 slows a process it judges out of sight, as Rift
  is behind a game, and capture at 120 fell to about 92 pictures a second
  within seconds; unthrottled it held 119.8 (Oct 16 2026, a test process
  with no window, so the app's own case is inferred, not measured). Windows
  10 has no flag for the timer and refused the whole request naming it, so
  there it asks again for execution speed alone (Nov 18 2026). FFmpeg's
  NVENC also holds one picture above 60 fps (`ffmpeg.rs`, `delay_frames`):
  waiting out each one at the idle clocks NVIDIA's driver drops to a few
  seconds into a share had kept it near 87 fps, and with it the viewer got
  118.7, at one more picture of delay (8 ms). The picture held comes out when
  the next goes in, and on a screen that has gone still none does: a share's
  pictures from Windows Graphics Capture or a Wayland compositor come only
  when something changes. So the last change stayed in the encoder until the
  still screen's repeat a second later (an RTX 3070 Ti kept a lone picture
  past half a second, Nov 11 2026). The encoder's thread now sends that
  picture again two pictures' time later, which brings it out: 18 ms at 120
  (`worker.rs`, `Session::holds_one_back`).
- **A still screen's lone picture is encoded at the idle clocks.** A picture now
  and then is too little work for NVIDIA's driver to raise the clocks, so each
  waits out a slow encode: on Windows 10, at 2K60 in H265, a still screen took
  77 to 163 ms a picture, a pointer moved four times a second 69 to 77 ms, and a
  moving screen 10.6 ms, with the GPU at P8 (210 MHz) throughout the first two
  (Nov 19 2026, an RTX 3070 Ti Laptop in a VM, `encoder: … send` in the log).
  So a change on a still screen, typing or a scrolled page, reaches a viewer
  about a tenth of a second later than one in motion. It is left that way: only
  an administrator can hold the clocks up, and keeping the GPU busy to stay
  awake would cost the power the idle clocks save, on a laptop most of all.
- **H265 from the GPU to the GPU.** On game footage
  at 11 Mbps it stayed at or above baseline H264 at 15 and level with High at 12, the
  least that did on both Intel and NVIDIA, and
  it gains most on a tight upload (`docs/gpu-codecs/RESEARCH.md`). Rift's encoder
  makes it (FFmpeg's `hevc_*`, on the GPU that makes the share's H264) and its
  decoder reads it, never in software. Verified Nov 7 2026 against a local server:
  encrypted, 40 keyframes in 20 s from Intel's and from NVIDIA's encoders with every
  picture drawn, so unlike H264 nothing in a slice needs rewriting; a keyframe's
  parameter sets are put back as H264's are (`encoder/h265.rs`). On game footage it
  follows a moved rate as H264 does, on both GPUs, down to 150 kbps on Intel. Intel's
  rate control lets go only on a picture of pure noise asked below what it can
  cost (13 times the target at 1 Mbps, 640x360); `rate_gate.rs` holds that back
  in a share. Auto sends it where the GPU encodes it, at 11 Mbps at 1080p60, unless
  sharpness was asked for, which stays on VP9. A viewer who cannot play it brings
  the share down (*Stepping a share down*, below).
- **H265 over a line that reorders packets.** LiveKit's Rust SDK offered a published
  video track without RTX, so libwebrtc sent its padding and probes on the video stream
  itself. The server forwards the late ones emptied, and a viewer's H265 packet buffer
  (libwebrtc's `H26xPacketBuffer`; H264 uses another) loses its place on enough of
  them and assembles nothing until it asks for a keyframe 3 s later: a friend's H265
  share froze every few seconds at every viewer. The fork now offers RTX (its
  `RIFT.md`), which moves the padding to the resend stream. Verified Nov 24 2026 with
  a recorded AMF H265 stream replayed through the Rust library to a local LiveKit, its
  sender delivering 30% of its packets up to 3 places late: 10 s with no picture in 60
  before, none after. Then live on the owner's server over mobile data (12–14% of
  packets late), two shares side by side to one viewer: the old build froze it 3 times
  in 3 minutes, the fixed one never.
- **H265 from a still screen.** libwebrtc reads LiveKit's start hint from the answer,
  and the server repeats it for H264 but not for H265, so an H265 track started at
  libwebrtc's 300 kbps. On a still screen its estimate then fell to the floor with
  nothing to climb back to. On Intel at 1080p60 a picture that then moved never reached
  90% of the cap in the 50 s measured, against 8 to 12 s for H264; on NVENC it took 16 to
  29 s. The LiveKit fork now puts the hint in the answer's H265 (its `RIFT.md`), and on
  Intel H265 took 10, 10 and 18 s, with H264 at 10 s (Nov 8 2026, `climb_live_test`, real
  screen). Moving from the start, or a viewer joining late to a moving picture, the two
  match: about 10 s, and already near full rate. The hint is capped at 1 Mbps: from 3 Mbps
  up the first probes go out at 5 Mbps, which a slow upload loses. On a 1 Mbps upload, sent
  after 14 s: no hint 848 kbps, 1 Mbps 762, 3 Mbps 647, 5 Mbps 741, 9.9 Mbps 706, with
  every hint climbing as fast on a fast link. The final code sent 811 kbps there at 41 fps
  in H265, against H264's 840 kbps at 20. On NVENC, with NVIDIA's card drawing the screen
  and nothing from Intel, H265 took 10, 10 and 8 s and H264 8 s, and on the 1 Mbps upload
  H265 sent 849 kbps at 56 fps against H264's 792 at 38 (Nov 8 2026, same test).
- **Probing a share's path.** Since Nov 19 2026 a share's start hint is capped at
  1 Mbps in every codec, as a camera's (the fork's `RIFT.md`): an H264 share had
  opened at 90% of its cap, which a slower upload lost. libwebrtc never probes above
  5 Mbps on a connection with no ceiling of its own, and LiveKit sets none, and it
  probes a quiet sender only for screen content, which a pre-encoded share cannot be.
  So after its first probes a 12 Mbps H264 share stood at 5 Mbps and climbed only as
  fast as it sent: a picture that moved after 20 s still took 14 s to reach its cap.
  A share connection now has a 100 Mbps ceiling and probes while quiet
  (`sharing/room.rs`): its first probes found about 27 Mbps, and a picture moving
  after 20 s had its cap within 2 s, in H265 too (Nov 19 2026, NVENC,
  `climb_live_test` on the local server). Not yet measured on a slow upload.
  Those first probes go out only with media, though, and a share whose first pictures
  came late lost them: on Windows 11 three of four shares took 20–30 s to reach a
  17 Mbps cap, and a window share that started minimised sat under 5 Mbps for 25 s,
  climbing at about 8% a second as a sender that fills its estimate does (Nov 19 2026).
  On Linux a share sending nothing for its first 10 s stood at its 1 Mbps start
  throughout, and reached a 12 Mbps cap 8–10 s after its pictures began. So a share now
  asks its connection for one probe, up to twice its cap, once its pictures flow (ten
  frames in a second), while WebRTC's estimate is under the cap (`first_probe.rs`, and
  `Room::probe_publisher` in the fork), and again on a connection made again. Not on
  the first frame: a share nobody watches is paused by the server and sends one in a
  while, and libwebrtc holds a probe to twice the cap only while the track sends, so a
  probe asked for then went to the connection's 100 Mbps ceiling (Windows 10, Nov 19
  2026). With it the same share had its cap within 2 s of its first pictures, three runs
  of three, and a share that moved from the start asked for none (Nov 19 2026, Intel
  VAAPI, H264, `climb_live_test` with `RIFT_CLIMB_SILENT` and `RIFT_CLIMB_PROBE`). In
  the app on Windows 10 (VM, NVENC H265, 2K at 17 Mbps beside Heaven) a whole-screen
  share nobody watched asked for none; when the first viewer came the estimate stood at
  1.1 Mbps, and a second after the probe the encoder had 16.7 Mbps of 39 available
  (Nov 19 2026). Not yet measured on a slow upload.
  The encoder hears a new rate without a frame passing too: the fork's pass-through
  encoder had handed it over with the next frame, and a share whose rate gate was
  holding pictures back to keep within a fallen estimate sent none, so it heard the
  estimate recover only when its encoder repeated a picture, up to a second later. It
  now hears within the encoder thread's 100 ms poll (Nov 19 2026, the fork's test; not
  measured live, which needs a link that loses packets).
- **A share that stopped on a slow upload.** When too much sent goes unacknowledged,
  WebRTC's congestion window drops every Nth frame before the pass-through encoder,
  which then holds the deltas after the gap and asks for a keyframe. At a low rate the
  frames ran key, delta, key, delta, and with every second one dropped each keyframe
  was. Nothing went out, so nothing was acknowledged and the window never reopened. It
  stopped for good in 4 of 8 H265 shares (0 of 8 in H264) on a 1 Mbps upload, with a
  9.9 Mbps start hint (Nov 8 2026, Intel, `climb_live_test`, the upload limited with
  `tc` on the LiveKit container). WebRTC's `DroppedFrames.CongestionWindow` counted every
  frame lost, and 3 keyframes of 53 got through. A keyframe asked for again straight
  away now waits one picture longer each time (`encoder/key_pacing.rs`), so no regular
  drop stays on it: 0 of 8 stopped, in the same test, and 0 of 8 on NVENC (0 of 3 in
  H264).
- **A frame two in the queue.** libwebrtc's encoder thread drops the older of
  two frames waiting for it. A raw frame loses nothing by it; a pre-encoded one
  breaks the chain until a keyframe, as above, so a busy PC whose encoder
  thread ran late paid a keyframe each time (the review of a friend's RDR2
  share, Nov 18 2026). The LiveKit fork's source now waits for the
  pass-through encoder to take a frame before handing over the next, at most
  20 ms, and only while the encoder keeps up, so a paused encoder costs one
  wait. A wait that runs out rests the waiting for a second, since the
  congestion window drops a frame in every few (`EncodedHandover`, its
  `RIFT.md`). The sharer's log counts the times the chain broke before the
  encoder. A frame stamped in the same millisecond as the one before is
  dropped too; libwebrtc's timestamp aligner keeps them a millisecond apart
  except where it clips a stamp to the clock. The drops could not be made
  to happen here: a 30 fps H264 test share pinned to one core with three
  busy loops on it broke no chain with the wait or without (Nov 19 2026,
  `live_gpu_h264_is_seen_with_the_key_and_by_nobody_else`), so the wait is
  shown to cost nothing, not yet to help.
- **A viewer losing packets.** A share is one stream, so a keyframe a viewer
  asks for goes to every viewer, and the gate then leaves pictures out to pay
  for it. LiveKit's server lets one request through each 500 ms for a stream of
  one layer, so a viewer whose link lost packets all the time made everyone's
  picture stutter twice a second (the review of a friend's RDR2 share, Nov 18
  2026). A GPU share now makes a keyframe a viewer asked for no sooner than a
  second after the last (`encoder/key_pacing.rs`). One the pass-through encoder
  needs to mend the chain, which every viewer is waiting for, still goes at
  once: the LiveKit fork raises it apart (`take_chain_repair_request`, its
  `RIFT.md`). A viewer joining within a second of a keyframe therefore waits
  up to a second more for its first picture. The sharer's estimate measures
  only its own link, so a viewer watching through Rust says, every 5 s while
  its watch connection loses 2% of packets or asks for two keyframes or more,
  what it lost, asked for and received (`watching/receive_report.rs`), and the
  sharer's log names it. The app publishes that as the `receives` attribute of
  the voice connection, since a watch connection may not set attributes, and
  clears it when the watch connection goes. A viewer receiving well says
  nothing, since every attribute change reaches every client, and the roster
  passes over a change to `receives` alone. A phone or a browser, watching on
  the call's connection, does not say. Verified Nov 19 2026 against a local
  LiveKit, with the watch connection asking for keyframes three times a second
  and the test publishing what it handed over
  (`live_watch_tells_the_sharer_only_when_it_receives_badly`). Through the
  app on Nov 20 2026: a Windows 10 viewer that lost 55% of packets for one 5 s
  was named in a Linux sharer's log and cleared 5 s later, and the second
  viewer, on Linux, was never named. A capped download did not make a viewer
  lose packets: with the VM held to 400 kbps of a 0.85 Mbps share, LiveKit
  sent it less (10 to 35 pictures a second), nothing was reported, and the
  other viewer had 60 a second with no wait over 100 ms. So the one-a-second
  pace for viewers' keyframes is not yet seen with packets really lost.
- **Stepping a share down.** A desktop share goes out as one stream, never a second
  encode, in the best of H265, H264, VP9 and VP8, from what was picked or Auto chose
  downwards, that everyone watching plays (`ShareLadder`). Each client publishes
  what it plays from the start of a call, as the `plays` attribute: WebRTC is asked
  about VP8 and VP9, and about H264 on phones and in browsers, whose decoders are the
  system's or the browser's. On Linux and Windows H264 is said only where the GPU
  decodes it: libwebrtc lists it everywhere, but there it would decode on the CPU,
  which Rift does not use, so a viewer under X11 or without a GPU decoder brings the
  share down to VP9. On Linux and Windows only the Rust watch connection on a GPU that
  decodes H265 adds that (`ViewerCodecs`), and on a Mac the watch connection where
  VideoToolbox decodes it in hardware (`VTIsHardwareDecodeSupported`; not yet driven
  on a Mac); an Android phone says H265 when its WebRTC
  lists it, which it does where the phone has a hardware H265 decoder. On Windows this is asked at the first join, before any watch
  has made the runner's device, so the adapter Flutter draws with answers for it
  (`rift_stream_adapter_luid`); until Nov 8 the missing device made every Windows
  viewer say VP9 and VP8 alone. Browsers and iPhones do not say H265, none having been
  tried, and neither does an old Rift, which says nothing and counts as everything but H265. A watch connection
  that gives out in a call takes H264 and H265 off the list until the next room, since
  the call's own connection has no H265 and decodes H264 on the CPU; on a Mac it
  takes only H265, since Apple's WebRTC decodes the call's H264 with VideoToolbox. Two cases still
  decode H264 on the CPU: a phone's or a browser's share, which does not step down, and an old
  sharer, which does not read `plays`. Only those watching
  count, connection by connection: somebody in the call who has not opened the
  stream changes nothing. The share goes down at once and climbs back 30 s after
  nobody needs the lower rung (`ShareRungFollow`), moving by republishing, as a
  codec picked from the menu does, so the picture blinks. Auto's bitrate follows
  the rung; one picked by hand stays. A codec that fails drops for the rest of the
  share, H265 to H264 and H264 to VP9, unless one is picked by hand. A server with
  H265 off (`room.enabled_codecs`; on by default since LiveKit 1.9.1) does not refuse
  a track in H265: publishing succeeds, the server lists it as VP8, and no picture
  reaches anyone. So the share reads the codecs from the join response and starts in
  H264 there, with a note. Each move publishes a new track, and a viewer may hear of
  the new track before the old one goes, so a watch connection lets a picture go only
  if it came from the track that left, and judges "no picture" by the new track alone.
  The old track's subscription can also land after the new one's, when a Watch makes
  the share step down at once, and take the picture's place for a moment: when it
  goes, the watch connection shows the share's picture still subscribed. Until Nov 28
  2026 it showed nothing, sound and no picture about one Watch in three for a viewer
  decoding on the CPU (`live_watch_keeps_a_picture_stepped_down_as_it_is_watched`).
  A client whose watched shares do not decode on the GPU (X11, Windows without a
  decoder, `RIFT_WATCH_DECODE=cpu`) does not offer H265 at all, though sending decodes
  nothing. The server settles a connection's codecs from its first video section, a
  receiving one, and only the pass-through decoder lists H265 there; without it the
  track went out as VP8 and no picture reached anyone. Such a client shares in H264.
  Driven Nov 7 2026 on Linux, Intel VAAPI, one 720p window: desktop to desktop in
  H265, a web watcher down to H264 and back 30 s after, three times over, a server
  with H265 off, and VP9 and VP8 from a test override. A Rust watcher's picture came
  back about 0.8 s after a move down, 0.25 s after a climb; the web watcher's took
  about 3 s. Driven the same day with NVIDIA alone drawing the screen, NVENC and CUDA,
  a whole 1080p60 screen at 11 Mbps: the same three cycles, with the Rust watcher's
  picture back about 0.95 s after a move down and 0.43 s after a climb, and the web
  watcher's by about 3 s. Under X11 the share read H264 at 12 Mbps and was seen. See
  `docs/gpu-codecs/CODEC_LADDER.md`.
- **Intel's low-power encoder, on Linux.** VAAPI on Intel's driver asks for the
  fixed-function encoder, since the default one runs on the shader cores a game
  needs. It may not open (it needs the HuC firmware for VBR), and then the share uses
  the default; the log says `, low power` when it did. AMD is not asked. Measured Nov 7
  2026 on an i7-12700H's Iris Xe, iHD 26.3.5, the app sharing the whole screen at
  1080p60 beside glmark2's terrain, uncapped, full screen on the same GPU, three runs
  each (a viewer was subscribed, but its picture is off while covered, so nothing was
  decoded during the game):

  | Beside the game | Default encoder | Low power |
  |---|---|---|
  | No share | 298 fps, p99 6.4 ms | 300 fps, p99 6.4 ms |
  | H264 at 12 Mbps | 235 fps, p99 6.6 ms | 265 fps, p99 4.9 ms |
  | H265 at 10 Mbps | 143 fps, p99 10.2 ms, the share at 50 fps | 265 fps, p99 4.9 ms |

  Most of what is left is the capture: the encoder alone, fed from a file, took under
  1% of the game's frames on low power, against 12% in H264 and 45% in H265 on the
  default. On NVENC with the game on NVIDIA, H265 cost no more than H264, about 3%
  against no share, and on AMD's VAAPI (RX 9070 XT, Mesa 26.2.5, Nov 8 2026, CS2 uncapped
  beside a 1080p60 share of its window) the same: 783 fps with no share, 754 in H264
  High, 756 in H265, the share at 60 in both (`docs/gpu-codecs/STEP4_AMD_LINUX.md`). On the
  same card under Windows, through AMF and with the game's sound shared too, the same shape at
  about twice the cost: 620, 566 in H264 High, 572 in H265, the share at 60 in both
  (`docs/gpu-codecs/STEP4_AMD_WINDOWS.md`). Low power's picture on three game clips (VMAF, CSGO / GTAV /
  Witcher 3): H265 at 10 Mbps 95.9 / 98.3 / 90.1, still above the default's H264 High
  at 12 (95.3 / 98.2 / 89.7) and baseline at 15 (94.1 / 98.1 / 88.1); its own H264
  High at 12 is 93.9 / 98.2 / 88.5, about baseline at 15. Its rate buffer is a tenth
  of a second, not a whole one: with a whole one, H265 answered any rate move, even
  of 0.5%, with a picture ten times the size, 1.15 to 1.36 times the target on a
  moving rate. With the short one both codecs stay within about 5% through moves, and
  the picture loses under 0.5 VMAF. Two cases run over, and `rate_gate.rs` holds the
  excess back: pure noise at 1 Mbps, 2.5 times, and H264 at 200 kbps, about twice. An Oct 9 note that this
  encoder ignored the rate (22 Mbps) no longer holds here, on iHD 26.2.4 or 26.3.5,
  though older drivers are untried. Windows' Quick Sync is not measured. These runs
  were at 10 Mbps, Auto's H265 until later that day; at 11 the picture is 96.8 / 98.4 /
  90.8, and the game was not run again.

  Other Intel GPUs, from Intel's driver documentation and not yet run on one. Arc's
  A series has only this encoder, so it should behave as measured here. From Meteor
  Lake on, Arc's B series included, the driver keeps this encoder behind the default
  entrypoint, so asking for it by name should fail and the share reopens on the
  default, which is the same encoder there. An H265 share keeps the short buffer
  through that reopening, in case those chips send the same oversized pictures. An
  H264 share goes back to the whole second, because on an older chip's shader encoder
  the short buffer took H264 far under its rate, to 0.07 of it at 1 Mbps with moves.
  With low power hidden from this GPU (Nov 7 2026, a shim in front of libva), H264
  kept its old numbers; H265 on the shader encoder ran 0.79 to 0.89 of a moving rate
  and held a still one, and lost at most 0.33 VMAF at 10 Mbps. That proves the
  reopening, not how those newer chips behave.
- **AV1 is parked.** AMD's encoder makes AV1 that WebRTC carries, but no viewer
  gets it encrypted: LiveKit's Rust SDK does not negotiate what the server needs
  to find an encrypted AV1 keyframe, and its JS SDK refuses to encrypt AV1. The
  encoder keeps AV1, with a live test that says when that changes. The full
  notes, including the AV1 findings, are kept on the `gpu-encoding` branch.
- **GPU H264 goes out in High profile** (below). A viewer decoding on the GPU
  pays nothing for it, and one still on the CPU pays more.
- **What LiveKit's encryption leaves readable has to be enough.** Its frame
  cryptor leaves an H264 frame's bytes up to the first slice in the clear and
  authenticates them, plus that slice's NAL header and the byte after it, and
  a receiver reads two things from there: the start codes, which it rebuilds
  in the four-byte form (`h264::with_long_start_codes`, Oct 4 2026), and the
  IDR's PPS id. FFmpeg's VAAPI encoder wrote slice types whose bits pushed the
  id one bit into the ciphertext, so about one keyframe in two named a PPS
  that did not exist; whoever was watching dropped it and the pictures after,
  for up to a second each time somebody joined. The build patches it to the
  short slice types NVENC writes (`third_party/ffmpeg/RIFT_PATCHES.md`). On
  Windows Intel's runtime writes the header itself, as type 7, for Quick Sync,
  with no setting to change it, on Linux so does Mesa's encoder for AMD
  whatever FFmpeg hands it, and on Windows so does AMD's AMF. So a share
  rewrites such a keyframe's header before LiveKit sees it
  (`h264::with_readable_pps_id`): the short type, and `idr_pic_id` made as
  many bits longer, so the slice data stays where it was. Measured Oct 16
  2026 on an Iris Xe, a viewer joining every 4 s: before, the one already
  watching fell to 36 fps with 45 keyframes asked for in a minute; after,
  60.0 fps and none; on an RX 9070 XT at 1440p60, 42.0 fps with 46 asked
  for, then 59.8 and none. A share logs a warning if a keyframe still puts the id
  past the readable byte (`h264::idr_readable_when_encrypted`); the GPU live
  test fails on one.
- **A GPU encoder is held to WebRTC's target before it encodes, not after.**
  WebRTC's frame dropper is off for pre-encoded frames (`webrtc-sys` 0.3.49),
  since a dropped H264 frame breaks every frame after it until the next
  keyframe. That leaves whatever an encoder makes beyond the target — variable
  bitrate on a fast game, or a moment's lag behind a falling estimate — waiting
  in WebRTC's send queue, and on a link that cannot carry it the picture falls
  behind its sound. So `RateGate` (`rate_gate.rs`) counts what the encoder makes
  against the target and leaves pictures out on the way in once it is 0.2 s
  ahead: a slow link gets fewer frames, never late ones. Measured Oct 9 2026
  (`bench_test.rs`, Linux NVENC at 120 fps on a 10 Mbit upload, the encoder
  made to ignore the target): without it every packet waited 1.1 s in the
  queue, the link lost them and the viewer decoded nothing; with it nothing
  waited or was lost and the viewer got 36 fps. An encoder that follows the
  target lost 56 pictures in 30 s, as the estimate fell, and held 120 fps.
  A keyframe, made whenever a viewer joins or loses packets, can cost a few
  pictures' worth at once, and what the gate leaves out after it is left out
  for every viewer; its log line counts those apart. Measured Oct 16 2026 at
  1440p60 and 8 Mbps with a viewer joining every 4 s: on a still screen of
  text Intel's VAAPI made keyframes of about 300 KB and left out about 12
  pictures after each, NVENC on Linux about 110 KB and 1 to 6; on a moving
  picture keyframes were 50 to 65 KB and nothing was left out. Halving the
  encoder's buffer took VAAPI's 12 to about 6 but left the keyframe of text
  softer (29.6 against 30.5 dB), and a still screen is what text is shared
  on, where a picture left out changes nothing on screen. So VAAPI's buffer stays
  at one second.

  NVENC and AMF are held to the gate's own 0.2 s instead, of WebRTC's target
  rather than the rate they are handed (`rate_gate::encoder_buffer_bits`). With a
  whole second, NVENC spends ahead on every busy stretch of a game, legitimately
  for it, and the gate then leaves out the pictures after it in a row: one freeze
  of a few hundred ms each time, every few seconds, on a link with room to spare
  (a friend's RDR2 share logged up to 14 left out every 5 s at full rate, Nov 18
  2026). Measured that day on an RTX 3070 Ti Laptop through the library, three
  game clips at 1080p60 with the rate moved 8 → 3 → 8 Mbps, the gate replayed
  over what came out: with a second, 7 to 32 pictures left out in each 10 s, in
  runs of up to 22; with 0.2 s, 0 to 7, all where the rate fell. With the rate
  held at 3, 6 or 11 Mbps (FFmpeg's own tool, the same settings), the two busiest
  clips lost none at 0.2 s against up to 83 with a second, and at 0.15 s every
  clip's picture stayed within 0.1 dB PSNR of the second's. The cost is a
  keyframe of still text: at 2 to 8 Mbps it comes out 5 to 15% smaller and 0.1
  to 1.6 dB softer, and half a second on it is still up to 2.5 dB softer. AMF
  takes the same buffer, in its latency-constrained mode (`vbr_latency`, with
  `enforce_hrd`). In the peak-constrained mode it overshot in bursts whatever it
  was told: an RX 9070 XT's 1440p60 H265 share of CS2 at its 17 Mbps cap, the
  camera panned the same way for 150 s, had about 350 of 9,000 pictures left out
  (up to 49 in 5 s), and `enforce_hrd` alone changed nothing measurable. In the
  latency-constrained mode, two runs had 22 and 26, nearly all 5 s spans none,
  at the same 8 to 17 Mbps sent (Nov 22 2026). Picture quality was not compared
  side by side, nor a falling rate on a weak link.
- **A GPU encoder's rate is scaled to the pictures that come**
  (`encoder/frame_rate.rs`). It is opened at the share's frame rate and
  budgets each picture as a share of it, so a game drawing at 40, or capture
  falling behind beside one, sent that much under WebRTC's target, and WebRTC
  lowered its estimate to what was sent: the next pictures got smaller
  budgets and the share talked itself down (a friend's whole-screen RDR2
  share at 0.3 to 2 Mbps on a 100 Mbps line, Nov 18 2026). The encoder is
  handed the target times the frame rate it was opened at over the rate
  pictures reached the feed in the last second, up to three times, and kept
  through a still spell. It is raised only when two seconds in a row call for a
  tenth more, and lowered as soon as it sits 0.02 above what they call for:
  moved only in steps of a tenth, a scale raised to 1.10 by one slow second
  stayed there while 59 of 60 pictures came, and the gate left out up to 40 of
  every 300 (AMD's AMF beside Warzone, Nov 22 2026). It is lowered within the
  second too, from a quarter of a second in, once more pictures have come than
  it budgets for: lowered only at the second's end, a scale of three from a
  game's menu stayed into gameplay, the encoder handed up to three times the
  target for a second or two while the gate left out the excess (found by
  reading the code, Nov 28 2026). The pictures are counted
  before the gate, or each it left out would make the next ones bigger, but
  after a step down to fewer of them (below), which they are then budgeted for. The
  gate itself still holds the encoder to the target. Proven by unit tests,
  the encoder thread fed half its rate (`half_the_pictures_get_twice_the_rate_each`)
  and a real 60 fps share that kept its scale at one (Nov 18 2026); a real
  share short of pictures has not been measured yet. VideoToolbox, on the
  Mac, is not scaled (`Session::budgets_by_picture`): its `AverageBitRate`
  is bits a second over the pictures' own timestamps, so it already spends
  the whole target at a slower picture rate, and scaled it would have sent up
  to three times it while the gate left out the excess (found by reading the
  code and Apple's header, Dec 5 2026; not measured on the Mac).
- **A GPU share steps down to what its connection carries** (`step_down.rs`).
  WebRTC lowers the size or frame rate of a picture it encodes itself, in the
  Prioritise row's order, but only passes a GPU's through: below what its size
  needs the encoder overshoots, and the gate leaves pictures out unevenly. So
  when the gate leaves out more than a tenth of the pictures in two 2 s windows
  back to back, the share takes a step down its ladder. Smoothness gives up size
  (2/3, 1/2, then 1/3 of each side, never under 360 rows), Sharpness frame rate
  (a half, then a third, never under 10 fps), and Balanced the first smaller
  size, then half the rate (from 50 fps), then size. A smaller picture opens the
  encoder again on the same track (`Video::reopen_gpu`), with no blink. Fewer
  pictures are an even share of those that come, chosen before the gate, and so
  before they are counted for the encoder's rate: each is budgeted for two.
  Nothing is judged for 5 s after a track's first picture, while WebRTC's
  estimate climbs from 1 Mbps, nor for 3 s after a step. A window of under
  thirty pictures, or one stretched by a still spell, is not judged either.
  Nor is one while WebRTC's target is within a tenth of the share's cap: the
  connection then carries the share, and pictures left out are the encoder's
  overshoot, which a smaller picture does not cure. Before this, AMD's AMF at
  its cap stepped down and climbed straight back every 13 to 60 s, with 35 to
  57 Mbps to spare, each step a new encoder and a keyframe (Nov 22 2026).
  So a still screen keeps its size at any rate, though a refused still picture
  is offered again every 100 ms. The share climbs back once WebRTC's target
  stays for 10 s at 0.03 bits per pixel of the step above (3.7 Mbps for
  1080p60, about twice what left nothing out below), or at nine tenths of the
  share's cap if that is lower, where stepping down is no longer judged. Going
  down again within 60 s of a climb doubles that wait, up to 160 s, and a climb
  that stands 60 s brings it back to 10 s. Climbing relies on WebRTC raising its estimate while the smaller
  picture is sent, which it does because the encoder spends what it is given.
  Nothing is judged while the server has paused the picture, which dynacast does
  while nobody watches (the track's layer is off, `publishing_layers`, read every
  second), and a viewer's arrival gets the 5 s a new track does. WebRTC's target
  stays where it was through a pause, 0.8 Mbps for a share started before anybody
  came, and the gate went on leaving pictures out against it: a 2K share on
  Windows 10 nobody watched stepped down to 960p within 20 s, and its first viewer
  waited 11 s for the full size. Held, the same share left out up to 139 pictures
  in 5 s while paused and kept its size, and its viewer had 2560x1440 at 58 fps
  and 13.5 of 17 Mbps in the first 5 s (Nov 19 2026, NVENC H265 beside Heaven). On
  Linux the target stood at the cap through a pause, so nothing was lost there.

  Measured Nov 18 2026 on an RTX 3070 Ti Laptop through the library. Two game
  clips ran at a fixed rate for 20 s, with the gate deciding before each
  picture and a keyframe every 5 s. CSGO in H264 at 0.3 Mbps left out 82% at
  1080p60, the worst second showing 5 pictures. At 720p60 it left out 39%, at
  540p60 5%, and at 1080p30 63%. At 0.6 Mbps it left out 44% at 1080p60 and 1%
  at 720p60. At 1 Mbps it left out 9% at 1080p60, and at 2 Mbps nothing at any
  size. GTAV and H265 left out less at each point: H265 at 1080p60 left out 70%
  (CSGO) and 22% (GTAV) at 0.3 Mbps. So at a given rate a smaller size goes
  further than half the frame rate. Keyframes at these rates were 2 to 40 KB,
  held small by the 0.2 s buffer above. Proven live on Linux the same day
  (`live_gpu_share_steps_down_and_back_up`), with NVENC and an X11 window of a
  game clip. With the gate made to leave out every other picture, the share
  stepped from 1280x720 to 852x480 on the same track and the viewer kept
  getting pictures. It climbed back 12 s after the gate was freed, in three runs
  of three. On Windows 10 in the app (Nov 20 2026, NVENC H265 1080p60 beside
  Heaven, the VM's upload policed to 400 kbps, Dave watching on Linux):
  Smoothness stepped 1080p60 to 720p60 within 7 s, then to 540p and 360p as
  the estimate fell to the 150 kbps floor. The viewer kept a picture, and the
  size held for two minutes at that limit. Freed, it climbed 360p to 1080p in
  58 s, 720p to 1080p in 13 s. Balanced went 1080p60, 720p60, 720p30 (no
  re-encode for the frame rate), then 540p30 and 360p30. A still desktop at the
  same limit kept 1080p. The limit there was a policer, which drops what is
  over it rather than queueing it: the estimate sat at 0.1 to 0.4 Mbps, and 6
  to 13 times in each 5 s the chain broke before WebRTC's encoder, each break
  a keyframe.

  Why, found on Linux the same night (Intel VAAPI H265, a noise picture,
  LiveKit's download policed from a container at 400 then 100 kbps): the
  estimate fell under the encoder's 150 kbps floor (`MIN_BITRATE_BPS`), to 30
  to 60 kbps, and the gate held the share to the floor rather than to WebRTC's
  target. It sent 0.4 Mbps into 100 kbps, the pacer a second behind and half
  the packets lost. The gate now holds to what WebRTC asks, and only the
  encoder keeps the floor, so fewer pictures go, each worth the floor's share:
  0.03 to 0.14 Mbps went out at the same limit, the pacer 10 to 700 ms behind,
  and mostly nothing lost. The chain still broke, up to 14 times in 5 s, and
  libwebrtc's own count put 74 to 234 frames a minute down to its congestion
  window, none to a busy encoder. That window is the round trip plus 350 ms at
  the target, a few KB at these rates, so one keyframe fills it. The frames
  after it are dropped before the pass-through encoder, and the keyframe that
  mends the chain fills the window again. Not fixed yet: libwebrtc can lower
  the target instead of dropping frames (`WebRTC-CongestionWindow` without
  `DropFrame`), which is a change to the fork, and not needed above a few hundred kbps: at
  1 Mbps the chain broke once as the limit began, then not at all for three
  minutes (libwebrtc counted 1 frame dropped, then none), 52 to 60 pictures a
  second at 360p, the pacer 0 to 20 ms behind. Also seen: a share started at
  1080p on that link sent one 205 KB keyframe of noise, which held a 30 kbps
  gate shut for most of a minute. The viewer gave up on Rust's picture after
  6 s, and the share moved to VP9.

  The same Windows 10 run with the fix (Nov 20, later): the estimate no
  longer sat at the floor but moved between 0.03 and 0.25 Mbps, the share
  sent about what it asked, the pacer 0 to 80 ms behind (once 266 ms) instead
  of 1.3 s, and nothing was lost. Smoothness stepped to 720p, 540p and 360p at
  4, 11 and 18 s, and freed it climbed back in 13, 26 and 39 s. At 360p the
  chain broke 0 to 13 times in 5 s: some stretches ran at 60 pictures a second
  with no keyframe, others fell to one a second, every picture a keyframe,
  for up to 20 s. Balanced's re-encodes after its frame-rate step now name
  30 fps.

  Those one-a-second stretches were the gate shut by keyframes it never let
  through, found by reading the code (the Nov 28 2026 review). Refusing
  pictures left the encoder hearing nothing, so it took the screen for still
  and repeated its last picture, a keyframe at once if one was wanted, without
  asking the gate, which counted every bit of it. Below the floor a keyframe
  was worth more than a second of WebRTC's target. The repeat a second later
  was dropped by the congestion window, which asked for the next keyframe,
  and so on: viewers got one a second of a picture the gate kept from being
  replaced. Since then nothing is repeated while the gate is leaving out the
  pictures that come, a keyframe wanted goes with the next one it lets
  through, and the gate counts no more than 1.5 s of the target ahead
  however big a frame was, so the 205 KB keyframe above holds it shut for
  1.5 s, not a minute.

  Measured on Linux on Nov 29 2026, with Intel VAAPI H265 sharing a full
  screen of noise at 1080p60 and LiveKit's download policed to 100 kbps from
  a container. A Rust viewer was on the same server
  (`live_gpu_screen_share_rate_climb`, 90 s a run). With Smoothness the share
  stepped down to 360p, where a keyframe is about 5 KB, and the code before
  the fix and after it looked alike. Sharpness keeps 1080p, where the
  encoder's keyframes ran to 200 to 600 KB. There the code before the fix
  locked up 30 s in, twice out of two: one picture a second went out, and the
  viewer had one a second for the rest of the run. After the fix the share
  came back to 6 to 20 pictures a second.

  That run also found a second fault. The cap was set at the target when a
  frame was counted. A 351 KB keyframe counted at 1.2 Mbps, early in the
  share, was still 1.8 Mbit when the target fell to 41 kbps, and it kept the
  gate shut for 45 s. The cap now follows the target as it falls. Two more
  runs had no gate shut for a whole 5 s report.

  The viewer still went without a picture for 4 to 8 s at times. VAAPI
  ignores its buffer size and made keyframes of 270 to 390 KB for a 41 kbps
  target, and each one takes many seconds to cross a 100 kbps link.

  Those keyframes come from the noise, not from real pictures. Checked offline
  on Nov 29 2026 with FFmpeg's own `hevc_vaapi` on the same Iris Xe, at 1080p60
  with a buffer of a tenth of a second, as the share sets it. On a real video
  and on a test pattern, a keyframe at 100 or 400 kbps was 4 to 12 KB, about
  what any 1080p keyframe costs, and the low-power encoder matched the default
  one within a few KB. On the noise at 400 kbps, the low-power encoder made
  keyframes of 36 to 78 KB, while the default one stayed under 2 KB.
  `max_frame_size` and `qmax` changed nothing there. So nothing was changed.

### On the Mac — [Driven on a Mac Dec 2 2026, VideoToolbox on Rift's ScreenCaptureKit stream]

A Mac shares H264 and H265 through **VideoToolbox's hardware encoder**
(`encoder/videotoolbox.rs`, its C in `rust/native/mac_share/vt_encoder.c`),
the third backend behind the same encoder thread, rate gate, step-down and
codec ladder as FFmpeg's. LiveKit's own Mac encoder is VideoToolbox too, but
it takes raw pictures through libwebrtc's frame dropper, so a share there
could not be held to WebRTC's target the way the other platforms' are, nor
step itself down. The session is opened on the hardware encoder only (a Mac
without one shares in VP9), in real time, with nothing reordered or held back
(`MaxFrameDelayCount` 0), H264 in Constrained High (plain High where that is
refused) or H265 Main, and VideoToolbox's low-latency rate control where it
takes it (it opens again without). Every move of WebRTC's target moves its
average rate and its cap (`DataRateLimits`): a second's worth of the target
and the rate gate's allowance, as NVENC's buffer is. A keyframe a viewer asks
for is forced; one comes unasked once a minute. Pictures are tagged BT.601 in
limited range, as FFmpeg's are. VideoToolbox hands each picture back as
length-prefixed NAL units with the parameter sets kept apart; they go out in
Annex B with four-byte start codes and the sets in front of every keyframe
(`vt_stream.rs`, tested on Linux), which is what encryption and a late viewer
need. H265 does not wait for a GPU decoder here: the Mac's libwebrtc decodes
H265 itself, so the share connection lists it.

**A Mac share in H264 or H265 runs on Rift's own ScreenCaptureKit stream**
(`capture_sck.rs`, `sck_capture.m`) with GPU capture on, the default. It puts
Apple's picker (`SCContentSharingPicker`) up itself, since libwebrtc's
capturer hands out no `SCContentFilter`, then captures what was picked at its
own pixel size, at twice the share's rate paced down (`pacer.rs`). Each picture
reaches VideoToolbox as its IOSurface, scaled, put between bars and converted to
NV12 on the GPU by VideoToolbox's pixel transfer, and never comes to the CPU.
A still screen sends nothing, so the encoder repeats its last picture
(`worker.rs`), and a raw feed (VP9 after a fall back or a step down) reads the
same pictures from memory and is sent the last one again on `still.rs`'s clock.
A closed picker is no failure, as under Wayland. VP8 and VP9 shares, and every
share with the switch off, stay on libwebrtc's capturer and its own picker,
whose pictures reach VideoToolbox from memory. Not done yet: telling viewers a
shared window is minimised.

Driven Dec 2 2026 on an M-series Mac mini (macOS 27.2, a 75 Hz display),
watched from Linux on Intel VAAPI. An H265 screen and an H264 screen (High)
went out on Rift's stream and decoded on the viewer's GPU in the right
colours, so the share connection does list H265. VideoToolbox refuses two
properties there, no picture held back and speed over quality (-12900), and
encodes anyway, about 9 ms a picture. At 120 fps the stream gave the display's
75; a still screen sends a few pictures a second. A viewer decoding on the CPU
(Linux under X11) took the share to VP9 on the same stream, picture unbroken. A
late viewer had its picture 1 s after pressing Watch. With LiveKit's ingress
policed to 3 Mbit (tc in a container on its network) a noise window stepped
from 1000x682 to 666x454 within 4 s and the gate held it near 2.2 Mbps, the
chain never broken. A cancelled picker said nothing; a closed window ended the
share; the switch off put the share on libwebrtc's capturer and E's picker
watch, still encoded by VideoToolbox; the share's sound came with both.
A shared window that changes size is followed. ScreenCaptureKit keeps the
size the stream was configured with and draws the content into it from its
corner: scaled down when the window grows, at its own size with black to the
right and below when it shrinks. So each picture's content rect, its scale to
fit and the display's pixels per point give the window's own size, and when
that changes the stream is configured to it (`follow:` in `sck_capture.m`).
The pictures then come at the window's size and are fitted and centred as on
every other platform. Driven Dec 4 2026 (Mac mini, Dave watching on Linux):
1000x732 shrunk to 500x682 went out centred between bars, grown to 1100x792
filled the picture, and a corner dragged by hand gave six new sizes in 80 ms,
the last one centred, with VideoToolbox dropping nothing.

Found by reading the code (review, Dec 5 2026), changed since, and not yet
driven on a Mac:
- The stream asks for sRGB (`colorSpaceName`). Left to the display, a P3
  screen's colours went flat when the share stepped to VP9, whose feed reads
  the bytes as sRGB.
- A picture VideoToolbox drops after taking it is owed (`Session::dropped`):
  a still screen repeats it at once, as a keyframe if it was to be one, where
  it had counted as sent and a viewer's keyframe waited for the next request.
- A session that VideoToolbox's encoder service took with it
  (`kVTInvalidSessionErr`, `kVTVideoEncoderMalfunctionErr`) is opened again,
  at most once a minute, before the share falls back to VP9 for good.
- Whether pictures are held back is what the session took: a Mac that
  refuses both `MaxFrameDelayCount` and the low-latency rate control gets the
  worker's push after a still picture (`holds_one_back`).
- A picture within 2% of the published shape fills it, as on the other
  platforms; letterboxed always, a 3024x1964 screen at 1662x1080 got a faint
  dark row.
- Each pass of the share's threads (capture, processing, encoder) drains an
  autorelease pool, as watching does since Dec 4.
- Apple's picker is an app-wide switch (`active`) that libwebrtc's capturer
  also keeps on while one of its own runs, so Rift's picker turns it off only
  if it was off before, and before Rust hears the answer. A start
  ScreenCaptureKit answers too late is stopped, so it cannot capture beside the
  capturer Rust falls back to. A size change is logged at most once a second,
  and a stream that stopped itself is not asked to stop again.

### H264 in High profile — [Implemented October 2026, off Oct 29 to Nov 7 2026]

A GPU share's H264 goes out in High profile instead of constrained baseline:
with no B-frames it adds CABAC and 8x8 transforms, which measured 12 to 20%
less rate at the same quality on motion and about 30% on text (Oct 19 2026,
Intel VAAPI with `ffenc.c`'s settings, offline). A share set by hand runs at the
rate its sharer picked, so there it can only sharpen the picture. Auto takes the
saving as upload instead: since Nov 7 2026 a desktop's H264 asks 12 Mbps at 1080p60,
where baseline asks 15 (`ShareEncoding.autoMbps`). On game footage High at 12 matched
baseline at 15 on Intel and NVIDIA (`docs/gpu-codecs/RESEARCH.md`, 1080p60 only; the
other sizes and rates scale from it, unmeasured).

It was off while every desktop viewer decoded on the CPU, and came back
(`encoder::SEND_H264_HIGH`) once they decode on the GPU, where it costs no more
CPU. Nov 7 2026, the same 10-second 600-picture clips on the laptop, no remote
desktop connected, best of three, CPU seconds, baseline then High:

| Clip | VAAPI (Iris Xe) | NVDEC (RTX 3070 Ti) | Software, one thread |
|---|---|---|---|
| Text, 4 Mbps | 0.17, 0.17 | 0.17, 0.16 | 0.55, 0.66 (+20%) |
| Zoom, 12 Mbps | 0.18, 0.18 | 0.18, 0.18 | 1.27, 2.12 (+67%) |
| Mixed, 6 Mbps | 0.17, 0.17 | 0.17, 0.17 | 0.83, 1.20 (+45%) |

That is FFmpeg alone, not the app, and the decoder chip's own load was not
measured. A viewer with no working GPU decoder, or on a server without watch
tokens, still decodes in software through the call's connection and pays that
extra, along with what it pays to draw. The encoder is asked for it (`EncoderSettings::h264_high`,
the library's `high`), and the track is published offering High alone
(`TrackPublishOptions::h264_high`, a patch in our LiveKit fork, its
`RIFT.md`), because the server answers in its own order, which puts
constrained baseline first. Getting LiveKit's SDK to send it at all took
three changes there, each found by a share that sent nothing.

What a viewer is told differs by connection. The server forwards the track
as High where it made the offer, as it does to the app's viewers, and under
constrained baseline's name where it did not, as to a Rust SDK viewer on one
connection; a decoder that plays High either way decodes it. Every viewer
tried does, Firefox included, though its WebRTC lists only baseline: on Oct 29
2026 Firefox 155 on Linux watched a High NVENC share on the web build, live at
about 60 fps, both through the system FFmpeg (its default there) and through
OpenH264 2.6 (`media.navigator.mediadatadecoder_h264_enabled` off, the
decoder it uses where there is no FFmpeg). Verified Oct 28 2026
with `live_gpu_h264_is_seen_with_the_key_and_by_nobody_else` on NVENC and
Intel VAAPI against livekit-server 1.13.7: the sharer negotiated `640032`
and sent an SPS of profile 100, every picture reached the viewer with the key
and none without it, and the baseline path still passed; the real-share test
resized, rejoined and fell back to VP9 in High. The app's own viewers played
a High share the same day: a Linux desktop, Chrome on the web, and an Android
phone (Exynos) on its hardware decoder, though that phone's WebRTC lists only
constrained baseline among its H264 decoders. Windows did the same on NVENC
and Quick Sync, sharing and watching, and a Windows Rift without the change
played a High share. AMD's AMF did on Nov 8 2026, on an RX 9070 XT: `ffprobe` read
High from it with Rift's options, the app said `H264 in High`, and the share was decoded
through D3D11 on the same card, with no `no sender capability`
(`docs/gpu-codecs/STEP4_AMD_WINDOWS.md`). On Nov 7 2026
`live_gpu_watch_decodes_each_codec_on_the_gpu` decoded a High share on Intel
VAAPI at the rate sent, encrypted, with NVENC and with VAAPI encoding it, and
the app did the same: Dave shared a window from VAAPI, its log saying High, and
Cara's said it decoded H264 on the Intel driver, the owner seeing a good
picture. On Nov 8 2026 AMD did the same under Linux, encoding High and decoding it
on radeonsi, with no `no sender capability`. Windows's D3D11 decoding was driven with High
on the RX 9070 XT the same day (above); NVDEC in the app is not yet.

## Starting to watch through the call — [Implemented November 2026]

A stream watched through the call's connection (the web, a phone, a desktop
where the Rust path is off or failed) is covered by loading dots until its
picture is clean (`DecryptedVideo`, `CleanPictureGate`). LiveKit's Flutter
SDK fits the receiver's decryptor only once the track is subscribed, by
which point frames are already arriving. The server asks the sharer for a
keyframe as the track is subscribed, so that keyframe usually goes through
the decoder still encrypted and decodes as garbage, and the frames after it
build on the garbage. The picture is clean only at the first keyframe after
decryption begins. A sharer sends no other keyframe unless one is asked
for, so the cover waited out its 3 s timeout nearly every time. That was
the late viewer's "about 3 s" on Linux, on Windows NVENC and on AMF from
textures: it depended on the viewer's path, not on the sharer's GPU.

So when decryption begins, the cover asks for a fresh keyframe
(`LiveKitCubit.renewPicture`). The SDK has no way to ask for one, but
LiveKit's server asks the sharer for a keyframe whenever a subscriber turns
a picture back on. So the picture is turned off for 300 ms and on again.
The server applies an "off" 100 ms after it arrives, and an "on" arriving
before then cancels it (`SubscribedTrack.UpdateSubscriberSettings`,
livekit-server 1.13), so the pause has to outlast that and the trip to the
server. The roster sync, which hands pictures back to adaptive stream, leaves
a picture alone while it is paused like this. A camera goes through the same
cover, but the roster sync passes cameras by, so the pause hands a camera back
to adaptive stream itself. From Nov 4 to Nov 13 2026 it did not, and every
camera in an encrypted call stopped after its first few frames for whoever
watched it (found on the web, where a viewer's inbound frames stood at 2–3). Rift's log says when decryption
began, how many keyframes had decoded before it, and whether the cover came
down on a clean keyframe or on the timeout.

Verified Nov 4 2026 on the local stack. A Linux release build, Dave sharing,
Cara watching through the call (`RIFT_WATCH_PATH=call`), five watches. In
four, one keyframe had decoded before decryption began. The picture was
clean 0.68–1.3 s after Watch, about 0.6 s after decryption began, and
never on the timeout; the owner saw it come almost at once. In the fifth no
keyframe had gone by yet, and the picture came at 0.25 s. Not yet tried on
the web, a phone or Windows, which run the same code.

## Watching a share through Rust — [Built November 2026, Linux and Windows; the Mac December 2026, driven there Dec 1, 4 and 5]

On a desktop, flutter_webrtc turned every decoded picture of a watched share
into RGBA on the CPU and uploaded that, which is most of what watching cost a
player (*Watching while Rift cannot be seen*, above). So on Linux a watched
share is received instead on a second, receive-only connection in Rust (the
*watch connection*, `rust/src/watching`), and the runner draws its pictures on
the GPU (`linux/runner/stream_texture.cc`): the three I420 planes of the
decoder's own buffer, lent to the runner when Flutter asks for a frame, are
uploaded as one-byte textures and turned into colour by a shader. Where the
GPU can, it decodes the picture too, and nothing of it comes to the CPU
(below). The design is in `docs/gpu-codecs/STEP3_PLAN.md`. On Windows the
runner draws the same planes with Direct3D 11 (`windows/runner/stream_texture.cpp`),
on a device of its own on the adapter Flutter draws with, waits for the GPU,
and hands Flutter the texture's shared handle, which ANGLE opens
(`docs/gpu-codecs/STEP3_WINDOWS.md`). Driven in the app Nov 4 (below), when
libwebrtc still decoded there on the CPU; it now decodes on the GPU through
D3D11 as well, VP8 aside (below). On the Mac (December 2026, driven Dec 1, 4
and 5) libwebrtc's own decoder is the GPU's for H264 and H265: LiveKit's
Mac build decodes both with VideoToolbox into IOSurface-backed NV12 pixel
buffers, and the runner (`macos/Runner/Native/RiftStreamTexture.mm`) hands each
to Flutter as it is, which samples it on the GPU (`watching/decoded/macos.rs`).
libwebrtc answers each picture's pixel buffer through an Objective-C object it
autoreleases, and a Rust thread drains no pool of its own, so LiveKit's fork
asks for it inside one (its `RIFT.md`, item 20). Without it every picture kept
its IOSurface: after six minutes at 45 a second Rift held 16,661, past macOS's
16,384 a process, and the decoder could make no more. The picture froze while
its data still came, Rift asked for keyframes over and over, and the stalls
were heard as ticks in the share's sound (found Dec 4 2026 watching an H265
share; with a pool, first in Rift and since Dec 5 in the fork, a minute's
watch held 10 to 12, three minutes of H264 13 or 14, and an hour of H264
at 60 a second 13 throughout).
VP8, VP9 and AV1 decode on the CPU into I420, which the runner copies into a
pooled NV12 buffer of its own. The last three pictures handed over stay held,
so no pool writes a buffer Flutter may still be drawing. Flutter's Mac engine
draws NV12 as BT.601, which is how libwebrtc's pictures are drawn on Linux too.
Rift has no GPU decoder of its own there, so nothing goes the pass-through way.

- **One connection per call,** `<user>~<device>_watch`, opened with the first
  share watched this way and closed with the last. The server mints it only
  while the device's voice connection is in the room (`get_channel_token`,
  `watch`). It subscribes to the watched shares' pictures and sound, by
  their sources (`Screenshare`, `ScreenshareAudio`), and nothing else: a
  phone shares on the connection it talks on, so its mic and camera sit
  beside the share, and taken by kind the mic played a second time over the
  call's copy (found by review Nov 5; `live_watch_takes_only_a_phones_share`).
- **Which way a share goes** is `LiveKitCubit`'s (`_RustWatchMixin`). A share
  goes through Rust when it can; otherwise it is received in the call's room,
  as before: on a build without stream textures (the phones and the
  browser), with `RIFT_WATCH_PATH=call`, on a server whose answer to `watch`
  names the voice identity (one from before it, where joining with that would
  push this device's own voice connection out of the call, so it is not asked
  again that call), and after anything on the Rust path fails. Then the shares
  it held go back to the room and stay there, so a picture never changes paths
  twice, and the next share watched, or the same one watched again, tries Rust
  first: most failures end within milliseconds and belong to one share. The
  slow ones are the 6 s below and a connection that will not open. The room's
  own track for a share Rust holds stays held (*Receiving a stream's picture*).
- **The key:** the watch connection keeps the call's keys in a ring of its
  own: every version the call has held, given when it opens, since a share
  begun before a rotation stays sealed under the key it began with, and then
  each version the call moves to. Given only the current one, a watch opened
  after a rotation showed such a share as loading dots, with no sound and
  no error (found by review Nov 5). On Windows (Nov 5), a share begun on v1
  and watched after a ban moved the call to v2 showed through Rust at once,
  sound and all.
- **No picture:** a watched share subscribed and on for 6 s with nothing
  shown (`NO_PICTURE_WITHIN`) is taken as a loss, and the call's connection
  watches instead: a share this ring cannot read decrypts to nothing and says
  nothing (`live_watch_gives_up_on_a_share_it_cannot_read`).
- **Unseen:** its pictures are turned off and on with the call's
  (`setWatchPicturesOn`).
- **The log** says once a minute how evenly a watched share's pictures came
  (`rust/src/watching/pace.rs`): how many came and were drawn, how many the
  window replaced before drawing them, and the waits over 100 ms with the
  longest. A wait over 100 ms is a jerk the viewer sees. Waits with pictures
  replaced point at the watcher's window; waits without, at the network or the
  sharer. Added Nov 18 after a stuttering H265
  share whose watcher's log could say nothing about its pictures.
- **The sharer's log** says every 5 s where pictures went, so a stutter can be
  placed from one bug report (added Nov 18 after a whole-screen game share
  reached its viewer at 1–18 fps). On libwebrtc's capturer, how many captures
  ran, how long each took and how often one ran past the next
  (`capture: libwebrtc's capturer: …`, `tick_report.rs`). On a GPU share, how
  many pictures reached the encoder's feed, how many the rate gate left out to
  fit WebRTC's target and how many a newer one replaced while the encoder was
  busy, and how many times the chain of frames broke before WebRTC's
  encoder, each a keyframe (`N pictures came; left out …`). For every share, WebRTC's own counts
  (`screenshare: sent N frames …`, `send_report.rs`): frames and keyframes
  sent, the rate against the target and the estimate, the PLI, FIR and NACK
  that viewers sent, the pacer's wait, the round trip and the loss, and what
  WebRTC says limits it. Few captures or pictures coming points at capture;
  pictures left out with the target far under the cap, at the estimate;
  keyframes every report with PLIs, at a viewer losing packets, which a
  viewer watching through Rust names (`a viewer (…) lost N% of packets`).
  On Rift's own Wayland stream, a picture the stream itself drops (marked
  corrupt, a compositor that did not finish drawing it, a buffer too small) is
  in the log at once and then every 5 s with a count (`pipewire: N picture(s)
  dropped since the last note, the last because …`), and the total at the end;
  until Nov 19 they were at a level the app's log never kept. A buffer that
  only moves the cursor is dropped as before, unlogged.
- **The sound** is played by Rust itself (`rust/src/watching/sound`), on a
  stream of its own on the Streams device (`AppState.streamOutputId`, the
  main output unless split off; *Where each sound plays*): PulseAudio's on Linux,
  and on Windows a WASAPI shared-mode stream, which counts its room from what
  the device still holds, as the mic test's playback does, and puts 30 ms of
  silence ahead when it ran dry. It holds about 30 ms on both once settled.
  On the Mac the same is a CoreAudio output unit fed through a queue the
  device empties (`watching/sound/macos.rs`, `hold.rs` shared with Windows),
  reopened on the default when its device goes; not yet driven on a Mac.
  Three stalls in a row on a chosen device give the sound back to the call,
  but the default is only reopened, never given up on: it can go quiet for
  seconds while it moves (Bluetooth headphones connecting), and given up on,
  the sound went on through the call's lower-quality path (review, Dec 5
  2026).
  The sound arrives on the system's clock and the output plays on its own, so
  `Drift` watches what the output holds and, when that wanders more than 8 ms
  from where it settled, stretches or squeezes a frame by one left-and-right
  pair. Before it, an output running fast left a 10 ms gap every 100 s or so at
  100 parts per million, and one running slow held more and more on Linux, so
  the sound fell further behind its picture, and on Windows had the ends of
  frames cut off. On Linux an output that stalls takes at most 40 ms past what
  it was asked to hold, and frames are dropped after that until it has room:
  everything written in a stall stayed queued, and `Drift` took it back at a
  pair a frame, a second behind for about eight minutes. Checked Nov 28 only
  that a healthy output drops nothing (a minute each at +1000, −1000 and no
  drift, into a null sink); PipeWire ignored a suspend, so no real stall was
  made. It is stereo and full band, where the call's playback ran a share's
  sound through libwebrtc's processing at 32 kHz (*How a call is played out
  on the desktop*, below). The cubit hands each share the volume the call
  would have played it at (`_syncRustSound`): its own volume times the
  call's, or nothing while it is muted, while deafened or while listening only
  to somebody else. At nothing the server stops sending it, as the call holds
  a sound nobody hears. The call's own copy is held all the while
  (`hearsRemoteAudio`, `playedElsewhere`), so it plays once. A player that
  cannot go on (an output that will not open, the sound server gone, three
  failed writes in a row on Windows) says so for its share (`SoundLost`), and
  the call plays that share's sound from its own copy until it is unwatched,
  while the picture stays on the watch connection: a player that only stopped
  left the share silent with the call's copy still held (found by review Nov
  5). Until Nov 28 it was a loss of the whole connection, which also took
  every share's picture back and the GPU codecs off for the rest of the call.
  Seen on Windows then (Nov 5, laptop, local stack): an output another program
  held, and three write failures forced in a debug build
  (`RIFT_WATCH_SOUND_FAIL_AFTER`), each sent the share back within 2 ms, the
  tone going on through the call at −19.9 dBFS; the sound alone going back has
  not been driven yet. The watch
  connection may unsubscribe a sound, which the call's must never do (*Receiving
  a call's audio*): this SDK gives a sound's decryptor the receiver itself,
  not an id two receivers can share. Where Rust has no player
  (`watchPlaysSound`: it has one on Linux, Windows and the Mac), the sound
  stays with the call. Windows does not turn Rust's stream down beside Rift's own call,
  though it does other apps' (*Windows turning other apps down*): it spares
  the process whose call it is. Measured Nov 4 into VB-Cable made the
  communications device (`live_watched_sound_is_not_turned_down_beside_a_call`):
  a call's stream opened in the same process left the tone at −15.3 dBFS; the
  same stream from another process took it to −33.3, 18 dB down, and back
  once it closed. Windows ducks only the communications device's own
  streams: with the cable not that device, neither moved it. **The level
  matches the call's** (Nov 4, Hybrid, H264, the release app): a window
  playing a 1 kHz tone at −20.0 dBFS into VB-Cable was shared, and the
  watcher's own playback was recorded by its process (WASAPI process
  loopback), so the tone itself stayed out. Through the call −20.02 dBFS in
  each ear, through Rust −20.00, at full volume. Windows' Communications
  setting was at Do nothing, so this says nothing more about ducking.
- **Decoded on the GPU** where it can be (`rust/src/watching/decode`,
  Linux and Windows). At start (`init_app`), before any room, Rust chooses how the
  process's LiveKit runtime decodes: where Rift's FFmpeg library loads and
  the session is Wayland (X11 is left out: GTK 3 drew there with GLX, which
  cannot take the pictures; Flutter 3.50 draws with EGL on X11 as well, which
  may take them, not tried), or on Windows where adapter 0 has a D3D11
  video decoder for H264 or VP9, the runtime decodes nothing (pass-through,
  from the LiveKit fork, `RIFT.md` there). Each watched share's picture is
  then read still encoded and decrypted, on a thread of its own, and decoded
  by FFmpeg on the GPU that draws the screen, by the rule sharing follows
  (`watch_decoder`): NVIDIA's only when it draws alone, else Intel's or
  AMD's (`native/ffenc/ffdec.h`). From Intel or AMD, through VAAPI, the
  surface leaves as two DMA-BUF layers, Y and interleaved UV, which the
  runner imports into EGL as two textures. From NVIDIA, through NVDEC on
  CUDA's primary context, the picture stays in CUDA's memory and the
  runner, with its GL context current, has the library copy it into two GL
  textures of its own (`rift_ffdec_copy_to_gl`, the way Moonlight does it),
  registered once and kept. Either way the shader reads Y and UV, in the
  matrix and range the stream says (BT.601, 709 or 2020, limited or full);
  libwebrtc's pictures are drawn BT.601 limited, as flutter_webrtc drew them.
  On Windows FFmpeg's D3D11 decoder runs on the runner's own device, the one
  it draws watched shares with on Flutter's adapter (the runner exports it,
  `rift_stream_d3d11_device`, so it never passes through Dart); each picture
  leaves as a slice of the decoder's texture array, which the runner's shader
  reads where it lies, or copies first where the driver will not let a
  shader read it. The device's multithread lock is FFmpeg's, and the runner
  holds it through each draw. VP8 is never decoded there: FFmpeg has no
  D3D11 decoder for it, so a VP8 share is watched through the call.
  The runtime is the process's, so the choice holds for the share
  connections too, which only send. A decoder starts at the stream's first
  keyframe and asks for one after a picture fails. A decoder 30 frames
  behind loses the backlog whole; the stream marks the frames after it
  (`after_gap`), and those wait for the keyframe asked for rather than
  decode against references thrown away, which smeared the picture (found
  by review Nov 5). On Windows (Nov 5, laptop, debug build, the
  decoder stalled 2 s by `RIFT_WATCH_DECODE_STALL_AT`): the stream flushed,
  the frames after it waited, logged, and a keyframe came within 0.5 s.
  A share is one stream, so that keyframe goes to every viewer, and a
  decoder that cannot keep up at all (its GPU busy with a game) falls behind
  again soon after it: one decoding 10 pictures a second of a 30 fps share
  fell behind every 1.5 s and made 12 keyframes in 20 s for everyone (a
  review of a game share, Nov 18). So a flush within 10 s of the last waits
  before asking, 1 s, then 2, then 4 at most, and a flush before that ask
  leaves it where it was; the fork leaves that ask to
  Rift (`reader_asks_after_flush`), where it asked at once itself. Measured
  Nov 19 by `live_watch_a_decoder_falling_behind_asks_less_often` (Linux,
  VAAPI): 5 keyframes in 20 s, and the slow viewer drew 85 pictures where
  it drew 197, since it waits longer for each keyframe. Heaven beside the
  watch never made it fall behind in the app on Windows 10 (Nov 20 2026): an
  RTX 3070 Ti decoding an 11 Mbps H265 1080p60 share, windowed or full
  screen on the other screen, kept 57.7 pictures a second. Its decode thread
  suspended for 0.7 s every 2 s did, and each fall put the 4 s ask off
  again, so none was asked while the falls lasted; since then a fall leaves
  a waiting ask where it is (`falling_behind_before_the_ask_does_not_put_it_off`).
  A share the GPU cannot
  decode, three keyframes in a row that fail (on Windows the first picture
  that fails once the device it decodes on was removed, since none decodes
  on it again), a runner that cannot import
  (it says so when it makes the texture, `takesGpuPictures`), a Windows
  runner whose device is on another adapter than the one Rust chose at
  start (Rust compares their LUIDs at each watch, `drawn_by_runner`; the
  runner once compared its own with adapter 0 at its first watch and kept
  the answer, and adapter 0 may have moved by then, found by review Nov 5;
  checked Nov 6 in unit tests on the RTX in Discrete, both ways, with a
  stand-in LUID for the other adapter, and in the app in Hybrid with
  Flutter on the RTX and Rust on the Iris Xe, refused and watched through
  the call), or a GPU
  picture the runner fails to import or copy (it hands it back undrawn,
  `rift_watch_frame_unlock`) sends the call back to watching through the
  call's connection. Elsewhere (X11, Windows without a decoder there,
  `RIFT_WATCH_DECODE=cpu`)
  libwebrtc decodes, as above. Rift's FFmpeg library carries the four
  decoders for it (H264, H265, VP8, VP9), through VAAPI and NVDEC, from 1.2 to
  4.2 MB on Linux.
- **Receive stats from the watch connection.** A share Rust holds has no
  track in the call, so the badge and the stats card ask Rust
  (`watch_share_stats`) for libwebrtc's own counters for its picture, and
  the call's sampler turns them into rates as it does the call's. Decoded on
  the GPU the size still counts, since the pass-through decoder hands
  libwebrtc a picture of the right size for each frame, but frames decoded
  are the pictures Rift's own decoder made (`frames::pictures`): libwebrtc
  counts each frame as it passes, before Rift's decoder skips, flushes or
  fails on it, so a stalled decoder read 60 a second (since Nov 28; not yet
  driven in the app). Verified Nov 3 in Rust
  (`live_watch_`, `live_gpu_watch`): the size and codec sent and 30 pictures a
  second for 30 sent, through CUDA for VP8, VP9 and H264. Then in the app
  (Nov 3, two clients, NVIDIA): the badge and the stats card showed the
  share's numbers as they do through the call, for VP9, H264 and VP8 decoded
  through CUDA.

Verified Nov 2 against the local stack, in Rust alone (`cargo test
live_watch_`): a watched synthetic share arrives at its size and shade,
unwatching stops it, and a share sealed under a rotated key is read once the
key is added. The sound was verified the same way (`cargo test
live_watched_sound`, into a null sink, its monitor recorded): a tone sent at
−15.2 dBFS into one ear came out at −15.2 dBFS in that ear and nothing in the
other, silent at volume 0 and back when turned up, 6 dB down at half, and silent
once unwatched. On Windows the same test (Nov 4) plays into VB-Cable and
records the cable's other end itself: −15.2 dBFS in each ear for −15.3 sent,
nothing in the other, −21.3 at half, and silent at 0 and once unwatched; with
no player (`PLAYS` false) it fails. In the Windows app (Nov 4, release build,
two clients on the local stack on this laptop): the watcher's log shows the
runner's device on the Iris Xe, the share watched through Rust at 1920×1080
and its sound on the chosen output, the server the `_watch` connection
joining; the picture moved with the right colours, and the stats card read
60 a second of H264. A lost device, faked in a debug build
(`RIFT_STREAM_TEXTURE_FAIL_AFTER`), sent the share back to the call 30 ms
later, still moving. Decoding on the GPU in the Windows app (Nov 4, the same
laptop in Hybrid, release build): the watcher's log shows H264 and VP9
decoded on the Iris Xe through D3D11, whole screen at 1920×1080 and a window
at 946×1032, 60 a second on the stats card; a VP8 share came through the
call's connection instead, named in the log, 5 ms after the watch connection
gave it up. The owner saw H264 and VP9 move with the right colours, a whole
screen and a window, through resizes, minimising and restoring, leaving and
rejoining, and quitting from the tray while watching. With music shared from
the whole screen and the watcher's output on VB-Cable, recorded from the
cable's other end: −20 to −33 dBFS on average, −91 (silence) deafened or
with the stream muted, back on undeafen and unmute, and lower with the
stream's volume at 19%. A lost device faked while a decoder's picture was
lent sent the share to the call 27 ms later, still moving, and the next
watch made a new device and decoded on the GPU again. From the click on
Watch to the picture: 508–550 ms through Rust (the picture about 270 ms
after the watch connection found the share) and 266–773 ms through the call.
A device removed while only the decoder was using it went unnoticed by the
runner before (found by review Nov 5): a failing decoder hands nothing over
to draw, so it waited for three keyframes, and every later watch was made
on the dead device and went back to the call, until Rift restarted. Now the
runner asks the device whether it was removed whenever it is handed out, to
a new watch or to Rust's decoder (`stream_device.cpp`), and lets a removed
one go; the decoder gives up at its first failed picture once its device
says it was removed. Checked Nov 5 on the laptop's RTX in Discrete
(`windows/runner/test/run.ps1`): a D3D11 device over D3D12, removed alone by
`RemoveDevice` with no driver reset, was let go by the next watch and by the
export, each saying so once; a real reset was not run.
The runner's wait for its draw could also answer early (found by review
Nov 5): a draw that took over a second was handed back, but its fence set
the wait's event when it finished after all, and the next draw's wait woke
on that at once and answered drawn with its own draw still on the GPU, a
picture ANGLE could read half drawn. Now a wait that wakes asks the fence
whether its own draw is done and waits on if not, and a wait that gives up
says so by name. Checked Nov 6 on the RTX in Discrete
(`windows/runner/test/run.ps1`): with the event left set by an earlier
draw, the wait answered drawn at once before the fix; after it, it waited
the time it was given, logged the timeout, and answered drawn only once the
fence was there. A draw that really takes over a second was not made.
Then in the Linux app (Linux debug build, two clients on the local
stack, Nov 2): the watcher's log shows the share watched through Rust and the
picture arriving at each size the sharer's window took, up to 1920×1048; the
owner saw it move with the right colours in the tile and full size. Minimised
and restored twice, the pictures went off and on; Stop watching closed the watch
connection, watching again opened a new one, and leaving closed it. No fallback
to the call. The sound through Rust was then heard in the app the same way (Nov
2): left and right where they belong, starting as watching began, following the
stream's volume, mute, deafen, Stop watching, a share restarted mid-watch and a
change of output device mid-share. The
first try played nothing until the slider moved: nothing told Rust the volume
until the next roster change, so the cubit now syncs the sound the moment Rust
takes a share. Decoding on the GPU was verified Nov 2 the same ways: in Rust
alone (`cargo test live_gpu_watch`, Iris Xe), an encrypted VP8, VP9 and H264
share each decoded on the GPU at the size sent, 89 to 91 pictures in 3 s of
a 30-a-second share, so none lost; the decoder alone (`native/ffenc/test.sh`,
`test_ffdec`) gives back the four colours sent at 1920×1080, imported and
drawn the runner's way. Then in the app: Cara's log shows H264 and then VP9
decoded on the Iris Xe each time she watched, through two size changes and
the pictures turned off and on, and the owner saw both move with the right
colours and heard the sound. On NVIDIA drawing alone (RTX 3070 Ti laptop,
Nov 2) the same: `live_gpu_watch` decoded VP8, VP9 and H264 through CUDA, 89
to 90 pictures in 3 s each; `test_ffdec cuda` gave back the four colours
after CUDA's copy into GL; and in the app the owner saw H264 and VP9 move
with the right colours, through resizes, minimising and rejoining, and the
first watch after joining from the sidebar showed its picture. On AMD (RX 9070
XT desktop, Mesa 26.2.5, Nov 3) the same through VAAPI on the card that draws
the screen, not the Ryzen's iGPU beside it: `live_gpu_watch` decoded VP9 and
H264, 90 to 91 pictures in 3 s, and VP8, which AMD's VCN cannot decode, gave
up with `the GPU cannot decode this Vp8`, as the test now expects of a codec
the driver lacks; in the app the owner saw H264 and VP9 (up to 120 a second)
with the right colours, through resizes, minimising and rejoining, and a VP8
share came through the call's connection instead. Each picture leaves as an
`R8` and a `GR88` layer of one DMA-BUF in AMD's tiled layout, which EGL
imports. Every number is in `docs/gpu-codecs/STEP3_AMD.md`.

Measured against the call's path Nov 3 (RTX 3070 Ti laptop, GNOME Wayland,
the Linux debug build with the Rust library in release, Dave sharing a window
of a moving test picture, Cara watching it large with the stats card open,
`threadtop` on Cara 3 × 20 s each; `RIFT_WATCH_PATH=call` for the call's path).
The window was 1000×1080 and the share reached Cara at 46–51 pictures a
second on both paths, all that was sent:

| Cara, whole process | Through Rust (NVDEC) | Through the call |
|---|---|---|
| H264 | 28–32% of a core | 39–41% |
| VP9 | 33–35% | 52–55% |

The difference is the decoder (libwebrtc's on the CPU, 10–11% of a core for
H264 and 21% for VP9; the GPU's decoder 3–4% busy through Rust) and 3% of
the raster thread (the convert and upload). What is left is the window
redrawn at the picture's rate: the raster thread at 11–13% and the main
thread at 11–13%, the same on both paths. The watch connection's own
threads add about 4%. A 1920×1080 H264 share through Rust cost 30%, less
than the call's path at half the size.

Measured again Nov 3 in the release build, at the size the plan is about:
Dave sharing the whole 1920×1080 screen with the test picture full screen
behind Cara's window, which covered about half of it:

| Cara, whole process | Through Rust (NVDEC) | Through the call |
|---|---|---|
| H264, 54–55 a second | 33–35% of a core | 56–59% |
| VP9, 60 a second | 37–41% | 71–88% |

At this size the call's path costs far more: libwebrtc's decoder 19% of a
core for H264 and about 37% for VP9, and its raster thread 20–27% against
12–16% through Rust, where the picture is not converted or uploaded. Through
Rust the GPU's decoder was 5–8% busy and Rust's decoding thread under 2%.
What is left is the redraw, the main and raster threads at 12–17% each, in
step with the picture's rate: the release build costs no less there than the
debug one.

On AMD (Nov 3, RX 9070 XT desktop, release build, the owner watching Dave's
whole 1920×1080 screen of ffplay's test picture from the laptop, 3 × 20 s each;
`RIFT_WATCH_DECODE=cpu` keeps the watch connection on libwebrtc's decoder):

| Watcher, whole process | Through Rust (VAAPI) | Rust, CPU decode | Through the call |
|---|---|---|---|
| H264, 53 a second | 32–34% of a core | 49–51% | 54–57% |
| VP9, 60 a second | 41–42% | 48–52% | 54–58% |

There the call's own audio thread (`webrtc_audio_module`) took 14–19% of a
core on every path, watching or not, and the redraw less than on NVIDIA (main
thread 7–14%, raster 2–4% through Rust). Playing CS2 uncapped beside it,
watching through Rust added 0.10 ms to a game frame and through the call 0.16
ms, with no frame over 16.7 ms (`docs/gpu-codecs/STEP3_AMD.md`).

On Windows (Nov 4, the laptop in Hybrid: Flutter on the Iris Xe; release
build; the sharer on the same PC, its window minimised, sharing the whole
1920×1080 screen with a moving test page on half of it and the watcher's
window on the other half; 3 × 20 s each of the watcher's whole process;
`RIFT_WATCH_PATH=call` for the call's path), with libwebrtc decoding on the
CPU on both paths:

| Watcher, whole process | Through Rust (CPU decode) | Through the call |
|---|---|---|
| H264, 60 a second | 92–97% of a core | 105–108% |
| VP9 | 107–110% | 127–130% |

The difference is the convert and upload the call's path does on the CPU;
the decoder is most of what is left, and goes with phase B. The VP9 share was
encoded on the CPU by the sharer beside it, and its rate was not read.

With phase B (Nov 4, the same set-up; `RIFT_WATCH_DECODE=cpu` keeps the watch
connection on libwebrtc's decoder; the stats card read 60 a second of VP9 at
10 Mbps and 61 of H264 at 14.4):

| Watcher, whole process | Through Rust (D3D11) | Rust, CPU decode | Through the call |
|---|---|---|---|
| H264, 60 a second | 70–76% of a core | 92–97% | 97–99% |
| VP9, 60 a second | 71–76% | 110–117% | 115–118% |

Decoded on the GPU, watching costs about a quarter less than through the
call for H264 and well over a third less for VP9. Where the rest goes was not
broken down by thread. The screen behind differed from phase A's runs, so the
two tables are not one series.

Playing CS2 beside it (Nov 4, the laptop in Discrete, where Flutter, the
decoder and the game share the RTX 3070 Ti; release build; CS2 in a 1280×720
window with the watcher's window beside it, since a game covering Rift turns
the stream's pictures off; the sharer and the shared page on the same PC in
every case; H264 at 946×1032; 3 × 60 s of PresentMon per case, uncapped):

| CS2, uncapped | Mean frame | Fps | p99 | Worst |
|---|---|---|---|---|
| Not watching | 3.15–3.20 ms | 313–318 | 5.7–5.8 ms | 8.0–21.4 ms |
| Through Rust (D3D11) | 3.31–3.43 ms | 292–302 | 6.0–6.2 ms | 9.0–9.8 ms |
| Through the call | 3.57–3.66 ms | 273–280 | 6.4–6.5 ms | 8.9–10.4 ms |

Watching through Rust added about 0.22 ms to a game frame and through the
call about 0.43 ms. No frame went over 16.7 ms while watching; not watching
had one each in two rounds (21 and 20 ms). Capped at 120, every case held
118–120 fps with a p99 of 11.5–11.7 ms. The stream's own rate and its
freezes were not recorded (`docs/gpu-codecs/STEP3_WINDOWS.md`).

The same in Hybrid (Nov 4; CS2 on the RTX, Flutter and the decoder on the
Iris Xe, which also shows CS2's frames; H264, the tile reading 720p60;
otherwise as above):

| CS2, uncapped | Mean frame | Fps | p99 | Frames over 16.7 ms a minute |
|---|---|---|---|---|
| Not watching | 6.92–7.36 ms | 136–145 | 13.1–15.1 ms | 9–45 |
| Through Rust (D3D11) | 7.49–8.76 ms | 114–134 | 14.7–16.8 ms | 14–71 |
| Through the call | 8.62–9.05 ms | 111–116 | 16.9–18.6 ms | 78–141 |

Watching through Rust added about 1.2 ms to a game frame and through the
call about 1.7 ms, each against the rounds between its own. CS2 runs at half
its Discrete rate here whether watched or not, with the RTX busy only
2.3–3.0 ms a frame, so something other than the RTX's work sets its pace;
that was not broken down. The worst frames (70–107 ms) came in rounds without
watching as well as with. Capped at 120, no case held it, not watching
included (103–108 fps).

On AMD (Nov 5, the RX 9070 XT desktop under Windows 11, the only GPU there;
release build; Dave sharing from the laptop; `docs/gpu-codecs/STEP3_AMD.md`,
*On Windows*). H264 and VP9 decoded on the 9070 XT through D3D11, the runner
reading the decoder's slices directly (the card makes shader views of them),
and VP8 through the call by name. The watcher's whole process, 3 × 20 s each,
Dave's whole 1920×1080 screen of a test picture:

| Watcher, whole process | Through Rust (D3D11) | Rust, CPU decode | Through the call |
|---|---|---|---|
| H264, 60 a second, about 13 Mbps | 77–80% of a core | 93–99% | 94–109% |
| VP9, 60 a second, about 10 Mbps | 72–76% | 100–106% | 102–113% |

CS2 uncapped in a window beside the watcher's, in front, standing still,
watching a moving bar shared as H264 1080p60, 3 × 60 s of PresentMon each:

| CS2, uncapped | Mean frame | Fps | p99 | Over 16.7 ms |
|---|---|---|---|---|
| Not watching | 1.627–1.629 ms | 614–615 | 3.33–3.35 ms | 0 |
| Through Rust (D3D11) | 1.744–1.768 ms | 566–573 | 3.57–3.59 ms | 0 |
| Through the call | 1.953–1.981 ms | 505–512 | 3.74–3.77 ms | 0 |

Watching through Rust added 0.13 ms to a game frame, through the call
0.34 ms. The stream itself was measured beside the game this time, from a
strip of the watcher's tile grabbed 240 times a second for 60 s: the bar
moved 60.0 times a second on both paths, its longest hold under 30 ms, so no
freeze over 50 ms. In 600 grabs of the tile with CS2 in front, none was torn
on either path.

## How a call is played out on the desktop — [Implemented October 2026]

On the desktop, everything a call plays — voices, a share's sound, a bot —
passes through WebRTC's audio processing module on its way out, not around
it. The library flutter_webrtc ships always installs a render
pre-processor (an empty one unless set), and with one installed WebRTC plays
the module's own copy of the audio instead of the audio. That copy runs at the
module's processing rate, and that is the capture rate, 16 kHz until the
microphone has recorded something. Somebody who joined muted and stayed muted
heard the whole call cut off just under 8 kHz; one unmute was enough to bring
it to the module's 32 kHz, and that held after muting again.

`PlayoutWarmup` closes that gap: joining without transmitting, the client
sends the microphone from one peer connection to another inside the process
for half a second, which is enough for the module to learn the rate, and closes
both. Nothing leaves the app and the call does not see the microphone open.
Once per session, since the rate holds until the app quits. Measured Oct 10
2026 on Linux: muted from the start went from a 7.3 kHz cut-off to 14 kHz, the
same as having unmuted.

**What it sends is silence.** The receiving end plays what it gets like any
call audio, so until Nov 5 2026 the warm-up played your own microphone back to
you for its half second, about 450 ms of it as loud as it was recorded. The
track now goes off before it is added. It still records, which is all the
module needs, and sends silence. Measured Nov 5 with a probe on the app's own
WebRTC build and a test microphone playing a tone: a 12 kHz test sound in the
call after the warm-up came through at the same level with the track off as
with it on, and was gone without the warm-up. What remains is libwebrtc's, not
the warm-up's: each time recording started (a second warm-up in the same run
too), about 40 ms of the microphone, some 15–20 dB down, reached the output,
with either end of the connection or both turned off. Whether a first unmute
in a call does the same was not measured. Since Nov 29 the noise filter's gate
is closed for the warm-up as well (`NoiseFilter.holdSilence`): the track being
off mutes it only after the audio processing, and a clip takes the mic there,
so a clip held the room of somebody who joined muted. Whether that also takes
the 40 ms out of the output was not measured.

**On Windows, libwebrtc is kept off the system's echo canceller.** With echo
cancellation on, its audio device asks for the Voice Capture DMO
(`CLSID_CWMAudioAEC`) when it is created, and when one is there it records
through it and turns its own canceller off. The DMO records 16 kHz mono, so the
module and its copy ran at 16 kHz once the microphone had started: a call heard
on Windows was cut just under 8 kHz, and every Windows microphone was sent that
way. It is also what the VM measured in October, 14 kHz until recording and
7.4 kHz with the warm-up. libwebrtc has no switch for it, so the runner registers
the DMO's class in its own process with a factory that refuses
(`windows/runner/echo_canceller.h`), and libwebrtc cancels echo itself at 48 kHz,
as on Linux. If registering fails, the DMO is used as before.

**On the Mac, the call runs on WebRTC's CoreAudio device module, with Apple's
voice processing off.** flutter_webrtc builds the Mac's call on WebRTC's
AVAudioEngine module, chosen upstream for Apple's Voice Processing I/O (VPIO):
Apple's echo canceller, noise suppressor and gain control, and VPIO turning
other apps' sound down. Fed speech through a virtual mic (BlackHole, Dec 1
2026), VPIO took the voice away within 30 s, and bypassing it did not last.
Turned off, the engine module did badly in two ways. It runs input and output
through one device unit, so a mic on another device than the speakers never
opened (-3010; a USB headset's mic beside the Mac mini's speakers, Dec 4
2026), and steered onto a private aggregate of the two it sent silence
(Dec 6 2026, the owner's headset mic): AVAudioEngine is reported to follow only the default
devices on the Mac. And closing a muted mic took its restart mode, which
stopped everything the Mac played for 0.15 to 0.2 s at each mute and unmute
(Dec 5 2026), a gap the owner heard and found bothersome.

So flutter_webrtc asks for WebRTC's CoreAudio module instead (patch 7 in
`third_party/flutter_webrtc/RIFT_PATCHES.md`). It opens the mic and the
speakers each on its own device; WebRTC's canceller, suppressor and gain
control run in software, as on Linux and Windows, with Rift's noise filter and
mic volume after them in the same place; and WebRTC stops recording by itself
when the call stops sending the mic, so a mute or deafen lets go of the mic
with nothing more from Rift. Push-to-talk between presses keeps it open, as
everywhere. The module ran a mic and speakers on one device (a headset)
through one IOProc, which runs every stream of the device, so muted, the mic
kept running and macOS's mic indicator stayed on. The Mac's `WebRTC.framework`
is therefore Rift's own build of webrtc-sdk's (same commit and settings,
macOS arm64 only) with a patch to the module: each side has its own IOProc,
running only its own side's streams. Rift's device picks reach the module
through `RiftCallRoute` (patch 8), which names devices by CoreAudio UID, and
a pick mid-call restarts only its own side. The route is the only thing that
moves a side: to its pick, to the default when the pick goes or the default
changes, and back when the pick returns. Upstream the module also moved a
side itself, on CoreAudio's thread, when the default changed or its device
went, and the two could restart one side at once (a review, Dec 6 2026); the
same patch stops that, and stops a side on a device that has gone without
waiting 2 s for it. WebRTC sets the module up afresh, both sides on the
default, with the first peer connection after none, so the route points both
again after each connection is made (a rejoin, or LiveKit's full reconnect).
A device another app holds for itself is refused at once: starting a side
there blocked for about 7 s before failing, with that side silent.

Driven on a Mac mini Dec 6 2026 (a debug build, in #voice with Cara on Linux,
BlackHole as the mic, macOS's own count of apps using input read every 100 ms,
the menu bar read by screenshot, what Rift played recorded through
ScreenCaptureKit, and Cara's output measured):

- BlackHole as both mic and output, the headset case: the mic let go 0.1 to
  0.3 s after each mute and came back on unmute, and the orange mic indicator
  was off while muted and on while not. Rift's playback ran through every mute
  and unmute with no added silence (the speech's own pauses, repeating every
  5.2 s, were all there and none longer). Cara heard the Mac at −16 to −18
  dBFS after each unmute and nothing while muted.
- BlackHole as the mic and the speakers as the output: the same release of the
  mic, the speakers running throughout, and the voice back after each unmute.
  This pair was silent on the engine module.
- Switching the output in settings mid-call, to a virtual output, the HP
  monitor and back to System default: each landed (CoreAudio showed the device
  running), the mic did not stop, and Cara heard the Mac steadily throughout.
- The chosen output unplugged mid-call (a virtual box taken away): the call
  moved to the default, and back once it returned, within about a second; the
  mic carried on. The module waited 2 s for the dead device first, so the Mac
  played nothing for 2 s at an unplug; since the route alone moves the call
  (the same evening, below), it plays on the default 0.25 s after the device
  goes.
- Push-to-talk: heard only while the key was held. A screen share with the mic
  toggled eight times: no crash, and the mic opened and closed during it (the
  CoreAudio module crashed in flutter_webrtc's screen-share issue 1990; that
  crash was not seen). A clip of the last minute held the call's sound.

After the review's fixes (Dec 6 2026, the same rig, the output picked or on
System default): the default output changed twice under a call on System
default, and the call followed within 20 ms each time; the picked output
unplugged, on the speakers 0.25 s later, and back 60 ms after it returned; the
pick returning and made the default at once, one move onto it, and the
default moved away after, none; mutes and unmutes let the mic go and took it
back; a second call in the same run opened the pick straight away, and still
heard devices come and go (the module's `AudioHardwareUnload` at the end of
the first call left the route's listener in place); a pick held by another
app (hog mode), refused with the call left playing. Not driven: LiveKit's full
reconnect itself, a pick that fails to start for another reason, and any of it
on the mic side, as the Mac mini's only mic is BlackHole.

The owner drove a real headset on Dec 6 2026 (`TESTING.md`): as both mic and
output, its mic with the Mac's speakers, and unplugging it mid-call and
plugging it in again. Not yet driven: a MacBook's own speakers and mics (whether
WebRTC's echo canceller does as well as Apple's there), a mic unplugged
mid-call, and the default mic changing mid-call. BlackHole (0.7.1) also goes
quiet for every reader a few seconds after Rift's playback leaves it; playing
into it again brings it back. That is BlackHole's buffer, not the call, and a
person whose mic is a loopback device like it could meet the same.

The module opens the mic before macOS has asked whether Rift may use it, and
on a person's first call it asked from there: coreaudiod holds the module's
`AudioDeviceCreateIOProcID` until the prompt is answered, and WebRTC's worker
thread with it, so the signaling thread, the main thread (in `getStats`) and
`RiftCallRoute`, all waiting on the worker, stood still too. Answered after
about 10 s, the call came up without the people already in it (the SDK gives
a track 10 s to find its participant); after 16 s the connect timed out and
said a firewall was to blame (Dec 7 2026, the signed release build). So a call
on the Mac asks first (`MicAccess`, the runner's `rift/mic_access`), after it
says it is connecting and before anything of the room exists, and the module
opens a mic whose question is already answered. The runner answers with a
BOOL, boxed as one: a comparison boxed as it stands is a C int, Dart's
`invokeMethod<bool>` threw on it, and every join after the first stood on
"Connecting…" until `MicAccess` caught any failure and went on. Driven the
same day on Rift Dev with the permission reset: the prompt over
"Connecting…", Allow after 16 s, and the call up both ways; Don't Allow, the
call up muted, hearing the others, with the notice that no mic is connected;
and a rejoin after each.

Without the DMO Windows has Linux's 16 kHz start, so the warm-up runs there too.
It adds no ducking: the old build already took another app's 17 kHz tone down
18 dB on joining muted, with nothing recording, and the warm-up build did the
same at the same moment. Windows' microphone icon should show for the half
second, as it did in October (not looked at this time). A PC with no microphone
has nothing to warm up with, so it should stay
at 16 kHz where the DMO's build played 14 kHz (not measured).

Measured Nov 5 2026 in the Windows 11 VM against 1.5.2-beta.10, the VM's output
into VB-Cable and the cable as its mic, so the mic hears everything the call
plays. Far end on Linux, noise filters off.

| | System canceller | Rift's own |
|---|---|---|
| Highs heard, echo cancellation on | 7.5 kHz | 15.0 kHz |
| Highs heard, joined muted | 14–15 kHz | 14–15 kHz (8 kHz without the warm-up) |
| Mic sent, 8–10 kHz | −56 dB | −16 dB |
| Echo sent, a voice call at −31 dBFS | −43 dBFS | −87 dBFS |
| Echo sent, a song shared at −30 dBFS | −47, −48, −76, −80, −85 dBFS | −69, −72, −73 dBFS (−60 just after an unmute) |
| Voice alone, gain | −10.7 dB | −9.8 dB |
| Voice over the far end, gain | −20 to −23 dB | −12 to −19 dB |

Rift's own is worse in three ways. **The far end's first unmute** after you join
takes your voice down harder: over a few seconds of speech, about 30 dB down for
a second or so in two runs of three, where the DMO's dip was 15–20 dB (the
"Linux" line in `TESTING.md`, *Elsewhere*). **Turning echo cancellation on
mid-call** takes it a while to settle, −52 to −81 dBFS at first. **A test sound
that jumps between the ears** leaked, mostly −20 to −30 dBFS with some seconds
near −90; the DMO also leaked it, −21 in one run and bursts of −38 to −65 in the
next, and the song above did not.

Neither canceller takes out sound played outside libwebrtc. A clip from another
app reached the far end at the same level on both. The Rust path's player is such
a stream, so its sound is not cancelled on Windows or Linux: on a real Windows
laptop on speakers (Nov 5), the other side heard the watched share come back
through the mic, by ear, not measured.

**Still true:** nothing above about 15 kHz survives. It comes from the
library, and fixing it means building it without the render pre-processor.
That was done and measured on Oct 12 2026 (the same stereo test sound, Linux:
15.0 kHz with the shipped library, 20.1 kHz without the pre-processor) and
left out: the gain is above most people's hearing, and it means building and
hosting WebRTC for every desktop platform. The copy keeps both channels: a
stereo share reached a Linux listener with each ear's tone 94 dB below the
other (earlier notes calling it mono had measured a mono sender). Web and
Android use other WebRTC builds and are not affected (not measured). The
Mac's, WebRTC-SDK, also has a render pre-processor in place (flutter_webrtc's
`AudioManager`, which the clip tap uses), and its copy is mono: the tap read
16 kHz from a call joined muted and 32 kHz once the mic had run (Dec 1 2026,
the clip's format line). Whether the Mac plays that copy, as the other
desktops do, was not measured, and the warm-up is off there until it is
(`HostPlatform.playoutFollowsMicRate`). WebRTC-SDK's configuration offers no
setting for a stereo render.

## Clipping a call — [Built November 2026, Windows and Linux; the Mac December 2026]

With clipping on (Settings, Clips), Rift keeps the last 30 seconds,
1 minute or 2 minutes of the call as you heard it. The clip shortcut (a fourth
call shortcut beside mute, deafen and leave, global like them) takes what is
kept at that moment and opens a trim view. There you choose a part, play it,
and **Save** it as a WAV file, or **Add to soundboard** as a 192 kbps stereo
MP3 through the soundboard's own add form, with its 30 s and 5 MB refusals.
Add is offered only with `manageSoundboard` on the server the clip was taken
on, inside that server's scope (`CallClipDialog.offersAdd`), and never for a
DM call, which has no soundboard. A line over the waveform is where Play
plays from (`ClipPreview`, `ClipPlayLine`): a click there moves it, a drag
scrubs it, and only a drag that starts on a handle moves the selection. Play
runs from the line to the end of the selection, or from past it to the end of
the clip (`ClipTrim.playRange`), the line stepped about 30 times a second, and
back where it started when it runs out. Pause keeps the point, and Space
plays and pauses. The cue player can only start and stop a sound, so a seek
while playing starts it again from the new point. A trim view opens only
while Rift is focused (`CallClipOpener`); up to five wait in turn
(`LiveKitState.pendingClips`). A clip taken with Rift in the background opens
if Rift is focused within 10 seconds of the press, and is otherwise let go:
it is in the Clips list, and nothing pops up the next time Rift is opened
(the owner's call, Nov 29; before then every such clip opened whenever Rift
was next seen). A sound of its own (Clips, under Settings → Sounds) says the
press was heard, since Rift may be behind a game. With Rift not focused, a
system notification says what was kept and that it is in Clips, one that
each press replaces (`clippedBackgroundText`, added Nov 24). **Delete**, beside Save, drops the clip from the ones kept on
the device after a question; the trim view holds the sound, not the kept clip,
so it finds it by the moment it was taken (`ClipLibrary.idAt`).

The shortcut is not the only way: a scissors button in the call's control
bar, beside the soundboard, opens a **Clips** card (`ClipsCard`) with "Clip
the last minute" (the same press), or, with clipping off, the setting's own
switch and its line about the call being told.

**The newest ten are kept on the device** (`ClipLibrary`), so a trim view
closed unsaved loses nothing. Every press that keeps something adds it before
the trim view opens, and the eleventh drops the oldest. The Clips card and
Settings' Clips tab list them (`ClipHistoryCubit`); a row opens
the clip in the trim view again, in the scope of the server it was taken on
while that is still on the list, so Add goes to that soundboard and nowhere
else. The list is grouped by day, newest first; each row can be deleted (its
bin takes the length's place under the pointer), or all at once after a
question. The card also shows the clip shortcut on its button once one is set.
A clip is the
decrypted sound of an encrypted call, other people's voices, so it is kept as
the saved conversations are: sealed with AES-256-GCM under a key derived from
the seed (`deriveClipKey`, `local-cache/clips:v1`), in two files under the
profile's `clips` folder, a small one the list is read from and the samples.
That is about 23 MB a two-minute clip, about 230 MB for ten. A copy the key
cannot open is deleted when found, and signing out deletes them all
(`VaultCubit.resetVault`). Save and Add are the person's choice to write a clip
out in the clear.

**Where it comes from.** The runner puts a tap on libwebrtc's render
pre-processing (`native/call_clip`, installed beside the noise filter), the
slot flutter_webrtc already fills with an empty processor, so filling it
changes nothing about what is played (*How a call is played out on the
desktop*). It sees the call mixed, in both channels, at the processing rate,
and keeps it in a ring at 48 kHz stereo 16-bit (`ClipStore`): about 23 MB for
2 minutes. The audio threads only try-lock it; a block that finds it busy is
dropped, which costs a clip 10 ms rather than the call a glitch. While
clipping is off nothing is kept and the tap returns at once. On the Mac the
same ring and noise filter are built into the Rust library and put on
flutter_webrtc's `AudioManager`, whose module hands its render pre-processing
and capture post-processing to objects added to it
(`native/call_clip/call_clip_mac.mm`, `native/noise_filter/noise_filter_mac.mm`,
put on by the runner's `rift_audio_processing_install`). Driven on a Mac mini
Dec 1 2026: the ring kept every block, with no gaps, but the call's side
arrives mono (above), so a Mac's clip has the same sound in both channels.

**What a clip holds:** voices, a sound share, bots, and a stream watched
through the call. Not:
- a stream watched through Rust, the usual way on the desktop: its sound plays
  from its own stream outside libwebrtc (*Watching a share through Rust*);
- soundboard sounds, which every listener plays locally outside the call;
- a voice hidden from you, which is never played to you;
- anything while you are deafened: libwebrtc plays nothing, so the ring keeps
  silence;
- your own microphone, unless "Include my mic" is on. Then the noise filter
  hands the ring the mic after its model, volume and gate, which is what the
  call hears from you, and it is mixed into both channels when a clip is
  taken, lined up by each block's arrival time. The voices are at the level
  Rift played them, after the call volume and each person's volume, and the
  mic at the level it was sent, so with the call volume turned down the
  others are quieter beside you in a clip too. While the playout warm-up
  runs (a join with the mic off) the gate is closed, so nothing of the room
  reaches a clip then.

Each clip logs what the ring took in since clipping started, for a bug report
about one: per side, the blocks and their rate, the seconds kept, the quiet
filled in and its longest gap, and how much of the mic was mixed in where
(`ClipStore::Stats`). On Windows 11 (VM, Nov 29, DPDFNet, someone talking the
whole time) both sides ran in real time with no gaps, and the mic went into
the whole minute. The mic in a clip is what the call sends: in that VM, with
echo cancellation on, the call turned the VM's voice down by 6 to 18 dB
while the other person talked, though nothing echoed (the call played on
another device), and the clip had it just as quiet. With echo cancellation
off the voice went out at full level.

Nothing above about 15 kHz is in a clip, for the reason given under the
playout section: it is exactly what was heard.

**Nobody is recorded before they are told.** Turning clipping on publishes a
`clipping` attribute (`VoiceAttributes`), and the ring starts writing only once
that publish has gone round (`ClipRecorder`). Off, leaving or moving to another
call stops writing first and throws the ring away; an open trim view keeps its
own copy. A move is told apart from a rejoin by the call's key
(`LiveKitState.callKey`, handed to `ClipRecorder.update`): until Nov 21 a
switch went through the rejoin path and kept the old call's audio, so a clip
joined it onto the new one (found in review). When Rift rejoins by itself (a
reconnect, a region move), writing stops at the drop and starts again only
after the flag is published to the new connection, so someone who joined in
the gap is never kept before they could see it. The ring keeps what it had:
it belongs to the call, not the connection, and a clip jumps over the pause
itself, however many there were with nothing played between them; the mic is
placed by the same reckoning. Restart to update is a new process, which comes
back with an empty ring and goes through the same gate. The flag a client sends with any
other change of its attributes is `ClipRecorder.claiming`, which turning
clipping off clears even while disconnected: before, a flag left from before
a rejoin was sent again to the next call. The quiet
on either side of a pause stays, as silence: libwebrtc hands the tap nothing while
the call is silent, so the ring fills such a stretch when sound comes back.
Each side reckons how far its own sound reaches, every block adding its own
length whenever it arrives, so blocks let through together (the audio thread
starved beside a game, a playout device that asks for 80 ms at a time) use up
the time they were late instead of being taken for quiet and then sound as
well: until Nov 30 each such burst put a hole in the clip and moved that side
against the other (review 32). A long quiet is noted rather than written out,
so the first block after minutes of it costs no more than any other; it had
cleared the whole ring inside one 10 ms block.
Before Nov 21 a rejoin in the middle of one dropped it, joining audio from
minutes earlier straight onto what came after (seen in the live check). A
clip taken during a quiet stretch is filled up to the press the same way
(`ClipStore::CatchUp`). Until Nov 21 it ended at the last sound, so a clip
pressed minutes after a tone held the whole tone (seen in the win11 check).

**What the others see.** A grey scissors mark, "Clipping on", by the
clipper's name on their tile and their sidebar row, for as long as the
attribute is set, the clipper's own included. And two notices:
- "Sam has clipping on", once per person per call, when you join and find
  them with it on or they turn it on. Several at once make one line ("Sam,
  Alex and 1 other have clipping on"). Leaving and joining again or turning it
  off and on does not repeat it. A call here is your own stay in the channel:
  leaving on purpose or switching calls starts afresh, Rift's own rejoins do
  not, and Restart to update does, since it is kept in memory.
- "Sam clipped the last minute", from a reliable data packet on `rift.clip`
  (`ClipSignal`, `{v: 2, type: "clipped", identity, seconds}`) sent by the
  server. The clipper's app asks `note_clip` (console 1.9.0), which checks
  that device's voice connection is in the room and sends the notice through
  LiveKit's API naming it; a packet from the API has no sender, which no
  member can fake, so the app believes only those, as it does a move. So a
  member without the soundboard or Speak, whose own packets LiveKit drops, is
  announced too. At most once a minute per person: the server keeps a minute
  per member (`note_clip_allowed`), and the receiver applies its own as the
  packet comes in (`ClipNoticeRules`); the length is held to 1–120 s. A
  modified client can still skip asking, so the attribute and its mark are
  what say someone can clip. On a server before 1.9.0 nobody is told: the
  clipper's own packet (version 1) is no longer believed.

Every client that joins a call shows the mark and both notices, phones and the
web included, though only Windows, Linux and the Mac can clip. **Rift versions from
before clipping show nothing**, neither the mark nor the notices, and nothing
on the clipper's side can change that. There is no permission to forbid it,
by the owner's choice: a call could always be recorded with other software.
Bots are not told.

Built Nov 21 2026 and covered by unit tests (the ring's wrap and resize, the
order of flag and writing, the notice rules, the trim and the formats, the kept
clips' sealing and limit, the Clips card). Driven live on Linux on Nov 21
(`TESTING.md`), the right channel's place in libwebrtc's buffer included,
checked with a tone in one ear at a time.

## CS2's dead players — [Built December 2026, Windows and Linux; driven with CS2 on Linux Dec 8 2026, not yet on Windows]

CS2 tells a program about one player only: the one on that computer's screen
(Game State Integration; others' state goes only to spectators and casters).
So each person's own Rift reports them, and only while it is set up, CS2 is
running and they are in the call (`Cs2DeadListener`).

- **What is sent:** `DeadReport` on the topic `rift.cs2`, reliable, sealed by
  the call's encryption like every data packet: whether this Rift reports,
  whether you are dead, and what "When I'm dead" asks of the living: a
  percent, 1–99 for Lower and 0 for Mute, or none for Normal. Sent when it changes, to everyone once this connection is in the call,
  and again as each person joins, once their connection is up
  (`ParticipantStateUpdatedEvent`, `active`): data sent to a connection still
  joining is not delivered to it. With the call's encryption on, the outer
  packet names no one, so that resend reaches everyone; receivers drop a
  report equal to the last. A packet with no sender or another version is
  dropped; a percent outside 0–99 is read as none, so the death still counts.
  Any member can write on the channel and each report re-applies every
  track, so one connection's reports take effect at most every 250 ms, the
  latest of any sooner ones after the wait (`DeadReportPacer`). Your own
  "When I'm dead" goes out once its slider rests, and again after a
  reconnect.
- **Dead** counts only while the map and the round are both `live`. Once you
  die, CS2 shows the player you spectate, so spectating counts as dead only
  after you were seen alive in that round; Rift starting mid-round, or a
  spectator, is never muted by mistake. Thirty seconds without a post (CS2's
  heartbeat is ten) is alive again: CS2 closed while you were dead.
- **What a listener does** with a dead player's voice, never a share's:
  Normal, Lower to a percent, or Mute, chosen in Settings → Activity for
  everyone and for one person in their right-click menu or profile
  (`DeadPlayerSettings.people`; Default there follows Settings). Both are
  offered only while the listener has it on themselves (`report`). Nothing
  is lowered for a listener whose own CS2 is not running beside the call and
  telling it (`cs2Self.reporting`), by their choice or the sender's: you
  mute others for dying only while they can do it to you, a player's "When
  I'm dead" is about the players still alive, and having set it up once is
  not playing (Dec 13: a listener not playing heard their friend lowered).
  A
  listener's choice for one person (their menu or profile) is what that
  person is heard at, overruling the sender's (since Dec 14; picking Normal
  for one person left them lowered by their own Lower); otherwise the
  quieter of the listener's choice for everyone and the sender's wins, Mute
  beating both. It multiplies the listener's own volume for that
  person (`_applyAudioSetting`). A percent plays as a person's volume slider
  at that reading does (cubed, `CallVolume.personGain`): 50% is 18 dB down,
  not 6. A mute holds the track here (`enabled = false`), never an
  unsubscribe. A listener who is dead too hears everyone as usual. Reports are
  kept by the connection that sent them (`deadReportOf` finds a person's), go
  when it leaves, and are all dropped when this Rift joins or rejoins the
  call, since everyone tells it again.
- **The rest of a dead player follows their voice** (`deadFactorOf`): muted
  for you, their speaking ring stays dark (`showsSpeaking`), on their other
  devices' tiles too, and the clips they press are silent; lowered, those
  clips are lowered by as much (`SoundboardVolume.resolve`). The volume is
  read at the press, so a clip already playing as they die plays on. Their
  sound or screen share is not theirs to lose: it plays and shows its ring.
  A track that arrives for someone muted this way is held from the start
  (`audioHeldOnArrival`). A ring that lit for a voice you could not hear
  said something that was not happening.
- **What shows:** nothing says who tells the call; the person's menu offers
  the choice for them (*CS2 volume*, its submenu headed *When dead in CS2*)
  only while yours does, whether or not theirs does: it can be chosen before
  they play, and the submenu and the profile card's row say it works only if
  they have it on too. Settings says, on a line of its own, that a player can
  be right-clicked for it. While they are dead their row and tile show a red
  controller (`VoiceStatusIcon.cs2Dead`,
  in place of the grey one that says they are playing a game) and their card
  says "Dead in CS2", with "· muted for you" or "· lowered for you" while
  your choice or theirs does that here (`ParticipantInfo.cs2DeadVolume`,
  `deadFactorOf`), so a voice gone quiet says why. Until Dec 9 a controller marked everyone who told the
  call, and the card said so, which read as "playing a game".
- **The file is put back.** Each time CS2 starts beside the call, Rift writes
  its file again if it is gone or says something else (`Cs2Config.ensure`):
  deleted by hand, or CS2 reinstalled or moved to another library. A CS2
  already running reads it the next time it starts.

## Sharing the game being played — [Implemented December 2026, driven on Linux X11 Dec 8]

While you are in a call and `RunningGameCubit` has a game, a card above the
call in the sidebar's dock (`DockGameCard`) names it, says "Not sharing", and
has a share button. While the share is the game's window it says "Sharing"
and the button stops it; that needs the window's process, so where the share
does not know it (a Wayland portal, and the Mac, where the system's picker
chooses) the card goes while anything is shared. While a share starts it
stays, its button off ("Starting a share…"), unless the share is plainly
another window's; while the game's share stops it says "Stopping…". So the
list above it does not jump twice at every start and stop. It is gone when
the game closes, and where the channel takes sharing away. It lives in the
sidebar alone: with the sidebar hidden, or in a phone-width window, there is
no card, and plain Share still shares the game as a window. Until Dec 9 it
was a "Share <game>" chip in the call bar, one more control in a row about
the call.

A press never starts a share. It opens the share dialog
(`ShareStarter.start` with the game, the same path as Share) on a game form:
the game's card in place of Entire screen and A window, the usual quality,
sound and Advanced below, and a Share button. The dialog
closes if the game stops while it is open.

- **Windows and X11**, where Rift lists the windows itself: the dialog lists
  them and takes the game's (`GameWindow.pick`): one a process of the game
  owns, the one titled like the game first (a launcher can be open beside
  it), on screen before minimised (alt-tabbing out of a full-screen game
  minimises it, and a minimised window is shared paused until opened); then
  any on screen. The dialog looks again every 3 s for as long as it is
  open, one look at a time, with the processes the game has by then: a
  launcher can start the game itself after the dialog opened, and close
  when it does, so a window gone is dropped and Share is off, with "Its
  window isn't open yet", until there is one again. The card shows
  a picture of the window where one can be taken. Sound is a window
  share's: on Windows the game's own.
- **Wayland and the Mac:** no app may name a window there, so Share closes
  the dialog and the desktop's or Apple's picker asks, then Wayland's sound
  choice, as for A window.

The share is an ordinary window share: what it says it shows is the game's
"Playing", found by the window's process as below.

## What a share says it shows — [Implemented December 2026]

A share says what it shows (#24): a whole screen, an app's window ("Google
Chrome"), a game ("Playing Counter-Strike 2") or a browser's tab, the app's
or game's icon, and whether it carries sound. Never a window's title, which can name what is
open in it.

- **Who can read it:** whoever holds the channel's key, which is its members:
  the voice list shows it before joining. It is sealed under
  `HMAC-SHA256(channelKey, "share-about:v1")` (`VoiceKeys.forShareAbout`),
  AES-256-GCM, as `a1.<keyVersion>.<iv>.<ciphertext>` in base64url
  (`ShareAboutSeal`). The plaintext is
  `{v:1, who, kind, name?, icon?, sound}`; `who` is the identity of the
  connection the share goes out on, so the text cannot be copied onto
  somebody else's share. The server and LiveKit carry it and can read none
  of it. 12 000 characters at most; an icon is a PNG of 48 px at most
  (`ShareIcon`). A DM call sends none: it has no voice list, and its key is
  no channel's.
- **Where it goes:** a desktop share's own connection carries it as the
  `about` attribute (`set_screenshare_about`, told again after a move or a
  rejoin, like `paused`); a phone's or a browser's rides the voice connection
  that carries its share. The sharer's `here` broadcast repeats it beside
  `sharing`, so the voice list of a member outside the call has it too.
  The server's `voice_roster` hands each share's `about` on as it found it
  on the connection (`about`, `{userId: sealed}`), so an app that opens the
  server mid-share has it before the sharer's next broadcast; the read
  decides for whoever has not spoken since, as it does for `sharing`
  (`VoiceLocations.mergeAbouts`).
- **How the window is named:** a window that belongs to a game #23 sees
  running is that game: by its process on Windows and X11, and on Wayland,
  where only the title is known for a game, by the title being the game's
  name, compared on the sharer's computer only. Otherwise the app: on Windows
  the program's own description and icon (`window_app`), on Linux its menu
  entry by the app id the desktop gave, or else by the program its `Exec`
  runs, as GNOME matches them (`LinuxAppIdentity`; PNG icons only),
  on the Mac nothing yet ("A window"). A Wayland window share without sound
  is picked by libwebrtc's own picker, which tells Rift nothing, so it is
  "A window" too, and an app named by an earlier pick and kept in settings is
  never read where the system's picker chose (`ShareAboutDescribe.pickedWindow`).
  A phone's share is always the whole screen. A browser's is what the
  browser's own picker chose, as its screen track reports it
  (`displaySurface`: a screen, a window, or a tab, "A browser tab"), with no
  name, and has sound when a share's sound track went out; neither is the
  dialog's to say. An app from before tabs reads one as "A window".
- **When it changes:** described when the share starts and when it switches,
  the sound mark follows a change of sound, and it is sealed again when the
  call's key rotates and after the share follows its call into a new room
  (`retellAbout`). A browser's or phone's share ended by the browser or by
  Android clears it too.
- **No switch for it:** every share says what it shows. The call sees the
  share itself, and only the channel's members can open the name. Until Dec 9
  2026 "Show what I share" in Settings → Activity could turn it off; it was
  dropped as a choice that hid nothing, and a save that still has it is read
  without it.
- **Who opens it:** each server's `ShareAboutCubit`, by person. The call's
  connections feed it for the call this device is in, the voice list's
  broadcasts for every other channel (`ShareAboutOffers`). For a person in
  this device's call only their connections count, and one carrying none says
  nothing: the connections are LiveKit's, bound to the person, while the list
  takes a description only from a signed `here` (`HereTrust`, `WIRE.md` §9)
  or the roster read, which are a step behind them. A connection's text
  counts only while it shares: a desktop's share connection, or a voice
  connection with a screen published (`LiveKitState.shareAbouts`), as on the
  server.
  A text opens only for a `who` of the person it is offered under, so a copy
  put on somebody else's share opens to nothing. The call's channel opens
  with the call's own ring; another channel with a read-only ring of its own
  (`ShareAboutKeys`), as a reviewer's reports do. A text under a version this
  device lacks is tried again once a minute until it opens or is replaced,
  since a rotation in a channel this device is not in rings no doorbell
  here. One that does not open is not shown: the share is drawn as before.
- **Where it shows:** a glass chip in the top left of the share's tile
  (`StreamAboutBadge`), saying a game's name without "Playing" (the tile is
  the share; since Dec 9, before which it sat beside the name); at the top
  of their card; and in a "<name> started sharing" toast for a screen share starting in
  this device's call (`shareStartedNotice`), which waits up to 2 s for the
  description and says "Their screen" if none comes. Never for your own.
  The voice list keeps the plain screen mark: until Dec 9 the row said what
  was shared in its place, which crowded a one-height row.
- **Proven:** driven Dec 8 2026 on Linux under X11 with two clients on the
  local stack (`TESTING.md`): an app's window, a game's, the entire screen,
  sound turned on mid-share, the switch off, and a client opening the server
  mid-share. Not yet on Windows, the Mac, Wayland, phones or the browser.

## Receiving a call's audio — [Implemented October 2026]

**Audio this client should not hear is held, never unsubscribed.** Deafened,
nothing is heard; a stream's sound only while it is watched; a share whose
owner has left, not at all (`hearsRemoteAudio`). The rest is turned off on the
device and the server is told to stop sending it (`disable()`), but the
subscription stays (`_AudioReceptionMixin`). Only your own share is dropped,
for good. A stream's picture is held as well (*Receiving a stream's picture*).

**Held from the moment it arrives.** A remote track plays as soon as WebRTC
has it, and the app hears of it later: on a join it waits until the room is
connected. So joining a call with a share in it played up to 80 ms of the
share's sound, just before the join chime (reported Nov 5 2026 on Windows and
Linux). Now every remote audio track is turned off the moment Dart hears of it
and turned on when it starts, unless the app says it is held
(`Room.audioHeldOnArrival`, asked with `hearsRemoteAudio`'s answer and
whether this device has the person muted;
`third_party/livekit_client/RIFT_PATCHES.md`, patches 9 and 10). Measured Nov 5
in the real app on the local stack, Linux, a 5 kHz tone as the share's sound:
the tone in 8 joins of 13 before, starting up to 56 ms before the hold, and in
none of 13 after. Starting a track first, patch 9 alone, had passed a probe
with no call encryption and did not stop it in the app.

The web needed one more step. Chrome can play a disabled track attached to an
`<audio>` element when sound starts, so a held track's element is muted until
the track is first turned on (patch 11). Measured Nov 5 in headless Chrome: 5 of
11 rapid rejoins began with 120–200 ms of the share's sound at full level, though
the held track was never turned on; none of 14 after.

Unsubscribing is what turned calls to static. It hands the track's slot on the
subscriber connection back to LiveKit's server, which gives the slot to the
next track to arrive, and a slot keeps the id of the track it was first made
for. Subscribing to that first track again opens a second slot under the same
id, and flutter_webrtc fits each new track's frame cryptor to the *first* slot
with the id it is handed. The other slot is left without one and plays its
frames still encrypted: loud static on the stream, then on every voice that
passes through that slot — a push-to-talk member republishes on every press —
until the call is joined again. Watching, stopping and watching again, the
join-time drop of streams nobody watched, and deafening all did that. Reported
Oct 19 2026 after watching a stream on Windows and on Linux; reproduced Oct 21
on the local stack with LiveKit's Flutter SDK and bot members in 4 of 12 runs,
and in none of 12 holding instead (`TESTING.md`). The plugin's lookup is
unchanged upstream as of Oct 21 2026, and something other than this client can
still subscribe a track again (a member's voice hidden from you and shown
again). So each audio track's arrival also checks the subscriber connection
for two receivers under one id (`_checkReceivers`, desktop and phone; the web
fits a cryptor to the receiver itself) and joins the call again if it finds
them, at most once a minute. On the local stack the shared id was there about
fifteen seconds before the static, so the rejoin usually beats it. Pictures
sharing an id are only logged: they are held now too, so this client does not
cause it, and it costs one picture.

**One voice silent to one listener, not yet explained.** Reported Dec 6 2026
from Linux on 2.2.1, and by a tester before: one member nobody else had
trouble with went silent for one listener until that listener rejoined. Their
mic was still subscribed when the call was left, and the log said nothing of
it — no failed key, no shared receiver id, no key move. So the log now says
when a voice's frame cryptor stops decrypting (and when it starts again), when
a subscription fails, and when this client holds or lets through a voice; and
a bug report sent from a call first writes every remote voice's state
(`logVoiceReception`): subscribed, asked to send, switched on, muted, its last
decryption state, and what its receiver took in over one second. Nothing
arriving, arriving undecrypted, and arriving but switched off each read
differently there.

It happened again on Dec 11 2026 (2.4.0): someone who had just joined could not be
heard by the two people already in the call, one there for nearly four hours,
until each of those listeners rejoined. The joiner's own two rejoins and a
restart changed nothing. Their ring stayed lit, and the server's log showed
their mic arriving at speaking rates the whole time (its sender reports, 25 to
40 packets a second while they talked). So their side and the server were
fine, and the fault sits between the server and a listener who had been
connected a long time, or in that listener's Rift. The reports came after the
listeners had rejoined, so their voice checks described the call fixed.

**So the call now catches it as it happens** (`_SilentVoicesMixin`,
`SilentVoiceWatch`). While the server says somebody is speaking, their
receiver is read once a second for the sound it has played
(`totalAudioEnergy`, measured after this listener's volume, so it is judged
as if at full volume). Four such readings with nothing above comfort noise
played since the last sound trip it. The first five seconds after a voice's
first reading never count, nor those of a new receiver under it (its total
starts again). A pause in speech adds nothing, since only readings the
server calls speaking are taken, and any sound heard starts the count again.
Only voices this listener means to hear are read: not while deafened, not a
voice held, muted here, or turned below about 37%, and never a stream's
sound. Nothing is judged while this listener's own connection is down or
coming back: only while LiveKit's room says connected, no reconnect is under
way, and the subscriber connection took something in since the last reading
(`SubscriberIntake`). With the network gone, whoever was mid-sentence stays
"speaking" (the server's word cannot arrive) and plays nothing, and a rejoin
over a dead network would end the call that LiveKit's own reconnect would
have kept; found in review before it shipped. After a reconnect every voice
gets its grace again. A trip writes the receivers and the full voice check to
the log while it is still wrong, checks it is still the same call, and joins
it again (`SilentVoiceRejoins`): at most once every two minutes and twice in
fifteen. A trip sooner logs one line and counts again, so a voice still
silent once a rejoin is allowed sets one off then. Past two, a fault the
rejoin does not fix (one on the speaker's side, which every listener would
trip on together) does not take the call away again: it logs once and says
"Can't hear …, reconnecting didn't help". Each rejoin that comes back says
"You couldn't hear …, so Rift reconnected the call". Both notices carry a
*Send a report* button that opens Report a bug with the sentence already in
it. Nothing reads stats while nobody is speaking. A platform whose stats leave
out `totalAudioEnergy` is never judged.

## Receiving a stream's picture — [Implemented November 2026]

**A picture nobody here is looking at is held, never unsubscribed.** An
unwatched stream, a stream the Rust watch connection holds, and a watched one
while nobody can see Rift are all turned off with `disable()`; the subscription
stays (`_PicturePauseMixin`). The server then has nobody to send the picture
to, as when nobody subscribes (dynacast), and Watch only turns it back on
(`clearEnabled`, so adaptive stream still decides for a tile out of sight).

Unsubscribing went wrong in two ways, both at a join. LiveKit's server
subscribes somebody joining to every track twice: when they join, and again
when their connection comes up ("participant active"). An unsubscribe sent
before the second pass is undone by it, and this client's drop could land
either side of it: 41 and 84 ms early in the two green runs read from the
server's debug log.

- The second pass opens a new receiver under the id of the one just dropped.
  The frame cryptor goes on the first with that id (*Receiving a call's audio*),
  so the live one draws the stream still encrypted: a green screen with a
  scrap of noise at the top, until Stop watching and Watch. Watch had to come
  soon after the join, as the track arrived. Reported Nov 6 2026; on the local
  stack, a phone sharing in H264, 2 of 4 rejoins, and the client logged
  `video receivers share an id` just before the green in the one run with that
  check on.
- Often no track arrives at the client to say the server is sending again. The
  stream was then downloaded and decoded, unwatched, until the call ended
  (15 to 33 Mbit/s and a video decoder at up to 17% of a core on a laptop's
  Windows), and Watch asked for what the server already sent, so nothing new
  arrived and the stage showed the sharer's avatar until Stop watching and
  Watch. Asking again on hearing the connection was active helped (Oct 25: one
  rejoin in four before, none in sixteen after) but did not close it: the runs
  above still had the last unsubscribe land before the second pass.

A subscription that is never taken back has nothing for either pass to undo.
A held track keeps its frame cryptor, which says it is decrypting once, so
`DecryptedVideo` asks `isDecrypting` when a cover goes up as well as listening,
and asks for a fresh keyframe either way (`renewPicture`). A picture counts as
clean only until it stops being watched, so each Watch is covered again.

Measured Nov 6 2026 on the local stack with LiveKit's debug log, Linux debug
client, a phone sharing in H264: 10 rejoins (some pressing Watch at once, some
after 10 s) and 14 Watches, all clean. No shared ids, no decoder errors, and no
unsubscribe of the picture on the server. The server had the picture off for
this client 0.25 to 0.7 s after each join, which is how long a join still
receives it. From Watch to the picture: 1.1 to 1.8 s on the first Watch of a
join, 0.75 to 1.45 s after. Not driven yet: a viewer on the Rust path (the local
stack's functions mint no watch connection), a phone or web viewer, Windows.

## Windows turning other apps down — [Implemented October 2026]

Windows lowers every other sound while an app has playback open through the
*communications* role ("ducking": 80% by default, set in the Sound window's
Communications tab). Measured Oct 10 2026 in a Windows 11 VM: such a stream
lowered a tone by 18 dB, the same speakers opened through the console role did
nothing, and a microphone alone did nothing. People notice it on their first
call and ask why their music went quiet.

Rift does not try to stop it. The setting is Windows', for every calling app,
and only takes effect when changed in that window (`WindowsSoundSettings`).
It says what happened instead. `rust/src/ducking.rs` registers for Windows'
duck notifications (`RegisterDuckNotification`, every session) and reads the
choice from the registry (`UserDuckingPreference`). A duck while the choice
lowers others puts "Did your other apps go quiet?" in the title bar during a Rift
call (`DuckingChip`) for a minute and a half (`DuckingCubit.hintFor`), then it
goes by itself; pressing it opens Settings → Voice & audio, scrolled to the
section and lit up. "Tell me when it happens" there turns it off
(`AppState.showDuckingHint`). It was a toast until Oct 24 2026, which was too
loud for a hint, and Windows reports a duck even when the person hears none (an
app may ignore it, or play on another device), so the toast also interrupted
people for nothing. The section shows the choice live, re-read when
the window regains focus, and draws Windows' four options with the one to pick
marked. **A change applies from the next call.** Windows keeps a duck until the
stream that caused it closes, so the section says to rejoin when the person
fixes it mid-call. With "Do nothing" set, Windows sends no duck at all.

## Speaking indicator

Encrypted frames cannot be measured by anyone without the key, but the level
travels beside them: each audio packet carries it in an RTP header extension the
frame encryption does not cover, so LiveKit's active-speaker detection works on
an encrypted call. Other people's indicators come from that. Your own is decided
on the device from the microphone's raw level, because the server reports only
the loudest few speakers on an interval and ordinary speech often never lit it.

## Rift beside a game — [Implemented October 2026]

People play while in a call, so on Windows what matters is not only how much
CPU a call takes but at what priority: a thread above a game's normal priority
takes a core from it whenever it wants one. libwebrtc gives each media queue its
priority, and by default it starts the queues that decode and hand on a received
video at `THREAD_PRIORITY_TIME_CRITICAL`, the highest a normal program can ask
for. The plugin turns on WebRTC's `WebRTC-MediaTaskQueuePriorities`, which gives
each queue one for its job instead: decoding and rendering a video above normal,
encoding the mic's Opus highest. Opus goes up, from normal; it takes a few
percent of a core, and a frame it is late with is a gap in your voice.

On Linux the same switch changes nothing: libwebrtc asks for real-time
scheduling, which an ordinary user is refused, so every queue stays at nice 0.

The mic's own thread is time-critical on Windows ("Pro Audio"), and libwebrtc
runs the noise model on it, so DPDFNet takes its share of every 10 ms ahead of
a game: 2 to 8 ms on ONNX Runtime, half a millisecond to 3 on Ceva's own
runtime, which Windows has had since Nov 12 2026 (below). That is a price
chosen on purpose. From Oct 25 to Oct 31 2026 the model
had a thread of its own at normal priority, sharing the cores with the game,
where a frame it was late with went out unfiltered. On that build (beta.9)
testers heard a Windows friend's voice crackle and cut out, so beta.10 let them
switch between the mic's thread and the model's own at each priority in a call.
The owner compared them by ear on Oct 30: the mic's thread sounded best, so
that is where the model runs, on Linux too, where the thread is at normal and
what goes is the wait for another thread. The same comparison had a setting to
hold Windows' 1 ms timer and stay unthrottled for the length of a call. It was
left out: its main reason was the mic's wait for the model's thread, which is
gone, and Rift already asks for that timer in a call without it (`powercfg
/energy` in the Windows 11 VM, Oct 30). A share holds both itself
(`rust/src/screenshare/capture.rs`). Not measured: Rift unthrottled or not
while a game covers it in a call.

A share is the other way round: its pictures are only as smooth as its
capture, conversion and encoder threads, and the game in front is what crowds
them out. A friend's share beside a game logged NVENC's send at 5 to 7 ms a
picture but up to 86 ms at worst (Nov 18 2026). So on Windows, since that day,
a share's `share-capture`, `share-frames` and `gpu-encoder` threads run above
normal, and while one runs the process asks for its GPU work at high priority
(`D3DKMTSetProcessSchedulingPriorityClass`, as Sunshine does; realtime is not
asked, since it can starve the desktop's compositor). Every device in the
process takes it: Rift's own, FFmpeg's encoder's and libwebrtc's DXGI
duplication's (`rust/src/screenshare/priority.rs`). Windows may refuse the GPU
step to a process without the privilege to raise priority; the log says which.
Windows granted it in every GPU share of the Rust live tests on Windows 11 (Nov 19 2026,
a VM with an RTX 3070 Ti). Not yet measured beside a GPU-bound game.

What the placement costs a game, measured Oct 25 2026 on a laptop's Windows,
the model on the mic's thread: with a stand-in game on every CPU, the game's
frames taking over 1.5 times its fastest went from 0.16–0.31% with the filter off to 0.83–0.92% on DPDFNet-2, and its
99.9th percentile from 8.2 to 12.2 ms. With the model on its own thread at
normal (measured the same day, the same laptop), CS2 limited mostly by the CPU ran
the same on DPDFNet-2 as with the filter off: 278–282 fps against 280–296, a
1% low of 100 against 99–107 and a 99.9th percentile of 10.5–10.7 ms against
10.1–10.9, with none of 34,025 frames of the voice late. The stand-in game,
which holds every CPU, still pays: 1.27–1.78% over 1.5 times and a 99.9th
percentile of 12.8–16.3 ms, with 1.8–2.5% of the voice sent unfiltered. One
step above normal sent none unfiltered, for the same cost to that game, and
was not tried in CS2. The model needs 30–40% of a core here, and a game that
holds every core loses it whichever thread runs it.

DPDFNet-8 is where a new install starts, as it was until Oct 24 and again since
Nov 6 2026, the owner's call: it keeps the voice most natural, and a computer too
slow for it goes over to DPDFNet-2 by itself for the rest of the call. Settings
saved in between stay on DPDFNet-2. Since Dec 14 2026 a drop that came while a
game was running lasts only as long as the game: 30 seconds after the last game
closes, DPDFNet-8 gets another go in the same call (`DpdfnetStepUp`), and drops
again by itself if the computer is still too slow. A drop from before the game
started stays for the call, as stepping up would only bring a moment of crackle
and the same drop. A drop up to 15 seconds before the scan saw the game is the
game's: the scan sees a game up to five seconds late, and launch is when its
load is heaviest. A channel switched to or a rejoin starts over, as a new call
does. DPDFNet-8 gets its new go at the end of a call and again as the next room
connects (`NoiseFilter.callStarting`): libwebrtc runs the mic through the filter
until the old room's connection closes, muted or not, and a busy computer could
drop it in those last frames, so the next call started on DPDFNet-2 (found in
review, Dec 14; not seen live). That change-over
looks only at how long the model takes (`SLOW_FRAME`), so it does not act on a
computer fast enough for the model beside a game. There DPDFNet-8 keeps taking
about 3 times DPDFNet-2's work (3.4 ms against 1.2 of each 10 ms on an i7-12700H's
performance core, Oct 14), on Windows ahead of the game. The owner played one
beside it on real Windows on Nov 6 and reported no stutter. Everything above is
DPDFNet-2, and all of it on ONNX Runtime; a game beside DPDFNet-8 was first
measured on Nov 12, on both runtimes (below).

Since Nov 12 2026 the model runs on Ceva's own runtime for it on Windows
(`native/dpdfnet`, `rust/src/dpdfnet/ceva.rs`): the code the models' maker
wrote for exactly these two, with their matrix products in 8-bit whole numbers
and AVX2 assembly, where ONNX Runtime runs each as a graph of some 470 small
steps. No setting of ONNX Runtime had made a difference worth having: its
optimisation levels, denormals as zero, and its memory options were all within
5% (the models as floats; Ceva publishes no 8-bit ONNX files). ONNX Runtime
stays for a CPU without AVX2 and FMA, which Ceva's needs. Linux has it too since
Nov 13 (`librift_dpdfnet.so`, built with gcc as Ceva build it); timed there on
the same laptop, in a test on made-up voice frames, a frame of DPDFNet-8 took 0.8 ms on a
performance core against ONNX Runtime's 3.5, and 2.8 on an efficiency core
against 7.9 (DPDFNet-2: 0.4 against 1.2, and 1.1 against 2.8). Measured that day on the i7-12700H's Windows, a
release build in a call with a second client deafened, the same build held to
ONNX Runtime for comparison (`RIFT_DPDFNET_ONNX`), 20 s each:

| The mic's thread, of one core | ONNX Runtime | Ceva's runtime |
|---|---|---|
| DPDFNet-2, silence | 21.1% | 5.4% |
| DPDFNet-2, speech | 21.2% | 6.4% |
| DPDFNet-8, silence | 48.1% | 11.6% |
| DPDFNet-8, speech | 50.8% | 12.2% |

DPDFNet-8's slowest frame of the call was 2.5 ms where it had been 7.4, and
none took over 5 ms where 1,833 of 7,293 had. So DPDFNet-8 now costs about
half of what DPDFNet-2 did. Silence costs what speech does on both: the model
does the same work whatever it hears. A GPU was not tried. A frame is a few
hundred tiny steps a hundred times a second, which a trip to the GPU and back
would cost more than, beside the game the change is for.

The sound, held against ONNX Runtime's: on 18 clips of speech in noise (five
mixed here, thirteen from DeepFilterNet's published samples, people recorded
near real noise and VoiceBank-DEMAND among them; both models) the two
runtimes' outputs
were 31 to 46 dB apart under the voice, with the same 50 ms delay, and the
owner, played pairs of them, heard no difference. On a made-up voice that
DPDFNet-2 half takes for noise they came 20 dB apart, where each turns it
down by a different few decibels. On a laptop with the AVX-VNNI kernels left
out, outside the app, DPDFNet-2 took 0.54 ms a frame against 0.43 and DPDFNet-8
1.21 against 0.93. An AMD CPU without AVX-VNNI runs fine on the AVX2 kernels.
This was measured on Nov 13 2026 on a Ryzen 9 7950X (Zen 4, whose AVX-512 VNNI
Ceva's check does not count) running Linux:

- Per frame: DPDFNet-2 took 0.34 ms against ONNX Runtime's 0.92, and DPDFNet-8
  took 0.83 against 2.78.
- In a call, the mic's thread used 11 to 12% of a core on DPDFNet-8, against
  32 to 33% on ONNX Runtime.
- The two runtimes' outputs came out the same as on Intel.

Beside a game, the same night on the same laptop: CS2 in front, uncapped, on a
local map with no bots and the player standing still, the same two clients in
the call and recorded speech into the mic, 60 s a round with PresentMon timing
the game's frames, each runtime and model twice and CS2 alone at the start and
end. The call took 6.3 to 6.6% of CS2's frame rate whichever ran the model
(335 frames a second alone, 313 to 314 in a call, both clients counted), and no
frame over 16.7 ms in any round. Its slowest 1% of frames went 0.33 ms longer
on Ceva's runtime and 0.42 on ONNX Runtime. CS2 alone drifted 7% between the
first round and the last, more than any gap between the two runtimes, so for
the game they are alike. The difference is on the mic's thread, which the game
pushes up from the quiet call's numbers:

| Beside CS2 | ONNX Runtime | Ceva's runtime |
|---|---|---|
| DPDFNet-2, the mic's thread | 34% of a core | 9 to 10% |
| DPDFNet-2, slowest frame | 5.1 to 6.3 ms, 2 or 3 over 5 ms | 2.0 ms, none over 5 |
| DPDFNet-8, the mic's thread | 34% (as DPDFNet-2, below) | 17 to 18% |
| DPDFNet-8, slowest frame | 10.8 to 11.6 ms, 9 to 11 over 5 ms | 4.1 ms, none over 5 |

On ONNX Runtime DPDFNet-8 went over to DPDFNet-2 in both its calls (`too slow
here`); on Ceva's runtime it stayed in both. So beside a game DPDFNet-8 now
keeps up, for what DPDFNet-2 costs the game.

Measured Oct 25 2026 on a laptop's Windows: receiving a 1080p60 stream, the
decoder took 25% of a core at time-critical while a stand-in game ran on every
CPU, and the game's frames taking over 1.5 times its fastest went from 0.13% to
0.76%. In the Windows 11 VM, watching a stream, `VideoDecoderQueue` and
`IncomingVideoStreamQueue` read 15 before the switch and 1 (above normal) after
it, and `AudioEncoderQueue` 0 and then 2. Not yet measured: a game beside a
watched stream with the switch on.

Waking up costs a game too, even with nothing to do. Flutter now runs Dart on
the Windows main thread by default, and every Dart timer is then a delayed task
for the engine's `TimerThread`. That thread keeps firing once one task has
fired: a later time does not replace a time that has passed, so it fires at
once, wakes the main thread, is handed the later time again and drops it
again. Rift idle on a server woke its main thread and that timer 1,000 times a
second each in the Windows 11 VM (a laptop's own Windows showed 2,500–5,500,
not yet measured with the change); an empty Flutter app, with no timers, did
not. The runner put Dart back on its own UI thread
(`UIThreadPolicy::RunOnSeparateThread`, `windows/runner/main.cpp`), where
Dart's timers never reach that thread. Found with a hook counting the main
thread's messages (all `WM_NULL` to `FlutterTaskRunnerWindow`) and who posted
them (the timer thread, 1,113 a second). The engine marks the policy for
removal, and it was to go when the engine scheduled a later time over a passed
one.

Measured Oct 25 2026 in the Windows 11 VM, Rift on a server with a call
running in its sidebar: the main thread woke 759–1,113 times a second idle and
1,746 in the call watching a stream; with Dart on its own thread 114–142 idle
and 172 in the call. A message notification showed and opened its channel
when clicked, typing and sending worked, and the call and the stream played.

Measured again Nov 13 2026 on Flutter 3.50, on a laptop's own Windows (Iris Xe
and an RTX), by the owner's Windows session: with
Dart on the main thread, the main thread switched 166 times a second idle and
666 in a call watching a share, against 96 and 285 on its own thread, and the
process used 40.8% of a core in that call against 27.1%. The runaway timer is
gone (nowhere near 1,000, where this laptop showed 2,500–5,500 before), though
the timer code reads the same, but Dart on the main thread still costs about a
seventh of a core in a call, which is what a game beside Rift pays. So Dart
stayed on its own thread then.

Measured again Nov 17 2026, by the owner's Windows session on the same laptop,
on three release builds: Dart on its own thread, Dart on the main thread, and
the main thread with every package updated. Watching a 720p60 share for 60 s,
the process used 23.7–27.7% of a core on its own thread and 25.5–28.2% on the
main thread with the RTX drawing, and 35.1–37.9% against 32.1–33.2% with the
Iris Xe drawing. The main thread woke about 485 times a second against 300,
about a point of a core. Idle, in a call and minimised, every build stayed
under 3%. Nov 13's 40.8% did not come back. So since Nov 2026 Dart runs on the
main thread again (`UIThreadPolicy::RunOnPlatformThread`), where window_manager's
native API, which drives the window over FFI, needs it. The runaway timer is
the thing to watch for if a later Flutter brings it back.

The same run found Rift busier after a call than before it: idle, the process
woke about 750 times a second after leaving a call it had watched a share in,
against 270 before. LiveKit's runtime was still running: its network,
signaling and worker threads, a frame cryptor's, and a synthetic audio device
ticking every 10 ms. `livekit` 0.10.1's `Room::close` never let go of a room's
remote participants, whose publications held the room's engine, so a room
closed while anyone else had a track published kept the runtime alive for the
rest of the process. The fork takes LiveKit's fix from 0.11.0 (its `RIFT.md`),
and `live_watch_leaves_nothing_running_after_the_call` checks the threads end
(verified Nov 18 2026 against livekit-server; it failed before the fix). Run
it on its own: the live tests before it drop rooms without closing them.

## The number format on Linux — [Fixed December 2026]

GTK applies the user's locale to the whole C library when Rift starts,
number format included. WebRTC writes a stats report as JSON with
`snprintf("%.16g")`, which follows that format, so with Brazilian
Portuguese numbers (German and French too) a value like `1.25` came out as
`1,25` and the report was not JSON. LiveKit's Rust SDK unwrapped the parse
inside WebRTC's callback, which aborts the process. Rift reads a share's
stats while it runs (`video_stats`), and a watcher reads what it receives
every few seconds (`report_receiving`, `watch_share_stats`). So with such
a number format, a screen share on Linux crashed Rift within seconds
(reported Dec 11 2026 on Zorin OS with pt_BR; reproduced Dec 12 with
`LC_NUMERIC=pt_BR.UTF-8`, sharing: the sender's `get_stats` in the fork's
`libwebrtc`, "key must be a string"). Watching goes through the
receiver's `get_stats`, which unwrapped the same way, so it would have
crashed too, but only sharing was reproduced. Nothing in Rift changes the
number format on Windows, the Mac or Android, though no one has run Rift
there with a decimal-comma number format.

The Linux runner sets `LC_NUMERIC` back to `C` right after GTK's startup
(`my_application_startup`), before the engine or any WebRTC thread starts;
the language, dates and text stay the user's, and Dart formats numbers
itself.

The fork no longer aborts on a report it cannot parse either: the read
returns an error (`RIFT.md`), which Rift treats as no reading, and the
first one is said in the log (`stats_read`), since a share would otherwise
go on with no send or receive reports and nothing to say why.
