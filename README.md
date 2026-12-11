<p align="center">
  <img src="assets/brand/rift-mark.svg" width="88" alt="Rift">
</p>

<h1 align="center">Rift</h1>

<p align="center">
  <b>Your own server. One account. Every community.</b><br>
  Chat, voice and game streaming on a server you own, end-to-end encrypted —<br>
  with one Rift account that still takes you to every other server.
</p>

<p align="center">
  <a href="https://github.com/awais-amjed/rift/releases/latest"><img src="https://img.shields.io/github/v/release/awais-amjed/rift?include_prereleases&style=flat-square&label=release&labelColor=14141A&color=9BA3FF" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/licence-GPL--3.0-9BA3FF?style=flat-square&labelColor=14141A" alt="GPL-3.0">
  <img src="https://img.shields.io/badge/download-Windows%20·%20Linux-9BA3FF?style=flat-square&labelColor=14141A" alt="Windows and Linux">
</p>

<p align="center">
  <a href="https://github.com/awais-amjed/rift/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp;
  <a href="https://joinrift.app">Website</a>
  &nbsp;·&nbsp;
  <a href="https://docs.joinrift.app">Run a server</a>
  &nbsp;·&nbsp;
  <a href="ARCHITECTURE.md">How it works</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/awais-amjed/rift-bot-sdk-node">Build a bot</a>
</p>

<br>

<p align="center">
  <img src=".github/assets/app-channels.png" width="880" alt="A Rift server: channels on the left, an encrypted conversation in the middle, members on the right">
</p>

<br>

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>Your server, still connected</h3>
      Run it on a spare PC or a small VPS: it's yours, and nobody can shut it
      down. One Rift account still joins every server, DMs friends on any of
      them, and finds communities and bots in a shared directory.
    </td>
    <td width="33%" valign="top">
      <h3>Game streaming, free</h3>
      Up to 4K, or 1440p at 120 fps, for everyone, encoded and decoded on the
      graphics card, with just the game's sound. Discord's free tier stops at
      720p and 30 fps (Dec 2026).
    </td>
    <td width="33%" valign="top">
      <h3>Encrypted on your device</h3>
      Messages, files, voice notes, calls and streams are sealed before they
      leave. The server stores ciphertext; neither its host nor Rift can read it.
      Open source, all the way down, so you can check.
    </td>
  </tr>
</table>

## Why Rift

Want a private place for just your friends? Run your own server, invite who
you like, and nobody else ever sees it. Want more? Open the server browser and
join bigger public communities, or find bots to add to yours. It's all in the
same app, with the same account.

<details>
<summary><b>What the hell is this?</b></summary>
<br>

Rift has three parts.

- **The app**, on your computer or phone. It holds your identity: one secret,
  made on your device, that never leaves it unencrypted.
- **Servers.** Anyone can run one, on a spare PC or a small VPS. A server holds
  a community: its channels, roles, messages, files and calls. Whoever runs it
  sets the rules.
- **Central**, run by the Rift project. It's the shared part that connects
  everything, and it's optional.

**Private or public, your call.** A new server is private. Only people you send
an invite link can join, and it isn't listed anywhere. If you want people to
find it, list it in the server browser. Listing is your choice, and you have to
prove you run the server, so nobody can list one that isn't theirs.

**One identity, every server.** You never sign up on a server. When you join
one, the app makes a key for that server alone from your one secret and signs in
with it, so no password is ever sent to a server. Each server sees a different
key, so two servers can't compare notes to match you up.

**Who can read what.** Messages and files are encrypted on your device before
they leave it. The server stores them but can't read them; the people in a
channel can, and that includes an admin who is in it. A DM, and a call in one,
is between the two of you alone: not even the server's owner can read or hear
it.

**What central does:**

- Keeps an encrypted backup of your identity, which it can't open, and lets
  friends find you by name.
- Lets you message anyone before you share a server. These DMs are for first
  contact: central keeps them 30 days, with a daily limit, though the devices
  in the conversation may keep copies. Longer conversations belong on a server
  you share.
- Runs the server browser and the bot directory.
- Wakes your phone when a message arrives.

It never gets a server's messages, files or calls. Those go between you and
that server only.

**Without central:** privacy mode keeps your identity on your device alone and
talks to nothing but the servers you join. You can still join any server from an
invite link, and chat, call and stream there. You give up the backup, being found
by name, and DMs outside a server you share. Servers don't depend on central: if
it went away, every server would keep working.

**An example:** you run a private server for your friends on an old PC, and
nobody else knows it exists. One evening you open the server browser, find a big
community for a game you play, and join it with the same app, no new account.
While you're there, you find a bot in the directory and add it to your own
server.

**Basically, it's Discord, but every server is self-hosted.**

[ARCHITECTURE.md](ARCHITECTURE.md) has the full design.

</details>

How Rift compares:

| | **Rift** | Discord | Fluxer | Stoat | Matrix (Element) | TeamSpeak 6 | Sharkord |
|:--|:--|:--|:--|:--|:--|:--|:--|
| **Run your own server** | **Yes** | No | Yes | Yes; only its web app connects | Yes | Yes (beta, 32 slots free) | Yes (alpha) |
| **One account across self-hosted servers** | **Yes** | — | No (planned 2027) | No | Yes, through federation | Yes, a portable identity | No; an account per server |
| **A directory of servers and bots** | **Servers and bots, from every Rift server** | Servers and apps, on Discord only | Curated communities; bots planned | Servers and bots, on stoat.chat only | Room lists per server; no bots | Server discovery; no bots | None |
| **Messages end-to-end encrypted** | **Yes, by default** | No | No (DMs planned 2027) | No | DMs and private rooms, by default | Opt-in, private chats only | No |
| **Calls end-to-end encrypted** | **Yes: voice, video and streams** | Yes (not Stage channels) | Not yet (planned) | No | Yes (Element Call) | Not documented | No |
| **Free screen share** | **4K 60 fps, or 1440p 120 fps** | 720p 30 fps; 4K 60 with Nitro¹ | 720p 30 fps; 4K 120 with Plutonium² | 720p 30 fps³ | Yes; no published limit | Up to 4K 60 fps (claimed) | Up to 4K and 120 fps in settings⁴ |
| **Open source** | **Yes (GPL / AGPL)** | No | Yes (AGPL) | Yes (AGPL) | Yes (AGPL) | No | Yes (MIT) |
| **Price** | **Free** | Free; Nitro $9.99/mo | Free; Plutonium $4.99/mo | Free | Free; paid plans for organisations | Free to self-host; hosted from $4.99/mo | Free |
| **Apps** | **Windows, Linux, Android, web** (macOS, iOS coming) | Windows, macOS, Linux, Android, iOS, web | Windows, macOS, Linux, Android, iOS, web | Windows, macOS, Linux, Android (beta), web | Windows, macOS, Linux, Android, iOS, web | Windows, macOS, Linux (beta); no TS6 mobile app | Windows, macOS, Linux, web; no mobile app |

<sub>Checked Dec 2 2026 against each project's own site, docs, blog or code. ¹ Server boosts raise streams to 1080p 60 fps on that server. ² Free for everyone on a self-hosted Fluxer server. ³ A self-hosted Stoat server can allow 1080p 30 fps. ⁴ The default is 720p 30 fps.</sub>

<details>
<summary><sub>Sources</sub></summary>

- **Discord:** [Go Live](https://support.discord.com/hc/en-us/articles/360040816151-Go-Live-and-Screen-Share), [Server Boosting](https://support.discord.com/hc/en-us/articles/360028038352-Server-Boosting-FAQ), [Nitro](https://discord.com/nitro), [call encryption](https://support.discord.com/hc/en-us/articles/25968222946071-End-to-End-Encryption-for-Audio-and-Video), [text not encrypted](https://discord.com/blog/every-voice-and-video-call-on-discord-is-now-end-to-end-encrypted), [discovery](https://support.discord.com/hc/en-us/articles/25323248535319-Discover-Tab)
- **Fluxer:** [Plutonium](https://fluxer.com/plutonium), [roadmap](https://fluxer.com/blog/roadmap-2026), [Explore](https://fluxer.com/help/verification-and-explore), [source](https://github.com/fluxerapp/fluxer)
- **Stoat:** [FAQ](https://developers.stoat.chat/faq/), [self-hosting](https://github.com/stoatchat/self-hosted), [screen share release](https://stoat.chat/release-notes/93eb1f4ec77444ca9fb13617e0e6c0b1), [Discover](https://stt.gg/discover)
- **Matrix (Element):** [encryption by default](https://matrix.org/blog/2020/05/06/cross-signing-and-end-to-end-encryption-by-default-is-here/), [Element Call](https://element.io/blog/we-have-lift-off-element-x-call-and-server-suite-are-ready/), [room directory](https://spec.matrix.org/v1.19/client-server-api/#published-room-directory), [pricing](https://element.io/en/pricing), [apps](https://element.io/download)
- **TeamSpeak 6:** [homepage](https://www.teamspeak.com/en/), [server](https://github.com/teamspeak/teamspeak6-server), [discovery](https://support.teamspeak.com/hc/en-us/articles/33189037504029-How-do-I-make-my-community-discoverable), [group chats](https://support.teamspeak.com/hc/en-us/articles/4523999467933), [chat encryption](https://community.teamspeak.com/t/what-does-the-encrypt-chat-do/63362), [hosted plans](https://support.teamspeak.com/hc/en-us/articles/26033099878045-Current-Community-Options), [downloads](https://www.teamspeak.com/en/downloads)
- **Sharkord:** [README](https://github.com/Sharkord/sharkord), [share settings](https://github.com/Sharkord/sharkord/blob/95fb76101d/apps/client/src/components/resolution-fps-control/index.tsx), [defaults](https://github.com/Sharkord/sharkord/blob/95fb76101d/apps/client/src/components/devices-provider/index.tsx), [desktop builds](https://github.com/Sharkord/sharkord/blob/95fb76101d/apps/desktop/electron-builder.yml)
- **Rift:** [ARCHITECTURE.md](ARCHITECTURE.md), [CALLS.md](CALLS.md)

</details>

Your messages stay on your server, sealed. The shared part, central, keeps
only your account, its encrypted backup and the directory, and it's optional:
privacy mode keeps your identity on your device alone.
[How the pieces fit](ARCHITECTURE.md).

## Get started

### 1. Install Rift

| Platform | Download |
|:--|:--|
| **Windows** · 64-bit | [`Rift-<version>-windows-x64-setup.exe`](https://github.com/awais-amjed/rift/releases/latest) |
| **Linux** · x86-64 | [`rift-<version>-linux-x64.AppImage`](https://github.com/awais-amjed/rift/releases/latest) |
| **Android** · 7 or newer | [Google Play](https://play.google.com/store/apps/details?id=com.codingfries.rift), or [`rift-<version>-android.apk`](https://github.com/awais-amjed/rift/releases/latest) |
| **Browser** | [web.joinrift.app](https://web.joinrift.app) |
| **macOS** · 14 or newer, Apple Silicon | [`rift-<version>-macos-arm64.zip`](https://github.com/awais-amjed/rift/releases/latest), from the first release that has it |
| **iOS** | On the way |

**Windows** — run the installer. It isn't signed yet, so Windows may say
*"Windows protected your PC"*: choose **More info**, then **Run anyway**.

**Linux** — make the AppImage executable and run it:

```bash
chmod +x rift-*-linux-x64.AppImage
./rift-*-linux-x64.AppImage
```

From its first start Rift is in your app menu, with its icon. It needs Ubuntu
24.04, Debian 13, Fedora 40, Mint 22 or newer, or any rolling distribution.

**macOS** — open the zip, drag Rift into Applications, and open it from
there. Rift is not notarized by Apple, so the first time macOS says it cannot
check it: close that message (not **Move to Trash**), open System Settings →
Privacy & Security, choose **Open Anyway** where it names Rift, and confirm.
After that it opens like any other app.

All three keep themselves up to date: Rift downloads a new version in the
background, says so in the title bar, and a restart puts it in place. On a Mac,
macOS then asks once for your login password so the new version can read your
keys: choose **Always Allow**. A Mac copy opened anywhere but where Finder put
it cannot update itself until it is moved into Applications.

**Android** — install it from Google Play, which keeps it up to date. Without
Google Play, open the APK once it has downloaded and allow installs from your
browser when Android asks. It works on every phone; the release also has one
APK per architecture (`arm64-v8a`, `armeabi-v7a`, `x86_64`) for whoever knows
theirs. It does not update itself: install the next release's APK over it. Play
signs its copy with a different key, so neither one updates the other:
uninstall to switch.

<details>
<summary><b>Rather have a folder?</b> Use the <code>.tar.gz</code></summary>
<br>

The release also has a `.tar.gz`. Unpack it and run `riftchat` inside; it offers
to add itself to your app menu, but does not update itself:

```bash
tar -xzf rift-*-linux-x64.tar.gz
./rift-*-linux-x64/riftchat
```

</details>

<details>
<summary><b>Starting with your computer</b></summary>
<br>

Rift opens when you sign in to your computer. **Settings → General → Startup**
turns that off, or has it start minimized, waiting in the tray.

</details>

### 2. Sign in

Open Rift and sign in with your Rift account. Your identity is backed up,
encrypted, and friends can find you by name.

<sub>Prefer not to give an email? **Privacy mode** keeps your identity on this device only — at the cost of the backup.</sub>

### 3. Join a server

- **Got an invite link?** Press **+** in the server list, then **Join server**,
  and paste it.
- **Looking for a community?** Press **+**, then **Browse servers**, to see
  the public ones, or say hello in the
  [public Lobby](https://joinrift.app/join#https://lobby.joinrift.app#cY2KkGZvAS).

### 4. Or run your own

Docker, about 4 GB of RAM and a domain pointing at the machine. Two commands,
then a setup page that generates every secret and hands you the first invite
link:

```bash
curl -fsSL -o docker-compose.yml https://joinrift.app/self-host/docker-compose.yml
docker compose up -d
```

The [installation guide](https://docs.joinrift.app/install/) walks through
every step, and [sizing the machine](https://docs.joinrift.app/sizing/) has
measured numbers for servers from fifty members to fifty thousand. There's a
local-testing mode for trying Rift on your own network first.

## Highlights

Private from the first message, and built for game nights as much as group
chats. Nothing here sits behind a subscription.

<table>
  <tr>
    <td width="50%" valign="top">
      <b>Yours, and private</b><br>
      Your own server, or a friend's, and one account for all of Rift.
      End-to-end encrypted messages, files, calls and streams, open source in
      every part.
    </td>
    <td width="50%" valign="top">
      <b>Screen sharing made for games</b><br>
      Up to 4K, or 1440p at 120 fps, free, encoded on your graphics card
      (NVIDIA, AMD or Intel) in H264 or H265, and decoded on your viewers' on
      Windows and Linux.
      Share a game window or your whole screen with just its sound, on Windows
      and Linux.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>A clear voice, hands on the game</b><br>
      Noise suppression runs on your own computer, up to DPDFNet's neural model.
      Push-to-talk and the mute, deafen and leave keys work while a game is in
      front, Linux under Wayland too.
    </td>
    <td valign="top">
      <b>Bots and webhooks</b><br>
      Build a bot in <a href="https://github.com/awais-amjed/rift-bot-sdk-node">TypeScript</a>
      or <a href="https://github.com/awais-amjed/rift-bot-sdk-rust">Rust</a>, with commands,
      panels, DMs and a voice of its own, in stereo for music. Webhooks post from
      anywhere. What a bot writes is marked, because the server can read it.
    </td>
  </tr>
</table>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <b>Channels and DMs</b><br>
      Text and voice channels, private channels, roles and permissions per
      channel, DMs on a server, and DMs with friends across servers.
    </td>
    <td width="50%" valign="top">
      <b>Calls and cameras</b><br>
      Drop into a voice channel, turn on your camera, or ring someone from a DM,
      with a key only the two of you can work out: not even the server's owner
      can listen in.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>The everyday tools</b><br>
      Replies, forwards, reactions, mentions, pins, polls, voice messages, a
      soundboard and videos that play in the chat. Link previews are made by
      the sender.
    </td>
    <td valign="top">
      <b>Your server, your rules</b><br>
      Set how long history is kept, how big an attachment can be, how many fit
      in a call, and how much storage it all gets.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>Moderation that fits</b><br>
      Reports, time-outs, kicks and bans for admins; for everyone, a say in who
      can message them and a block that works.
    </td>
    <td valign="top">
      <b>Sensitive images and videos, blurred for you</b><br>
      A classifier that runs on your device, since a server can't scan what it
      can't read.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>Watch while you chat</b><br>
      A stream floats over the chat while you read and reply. Calls, streams and
      sounds can each play on their own speakers or headset.
    </td>
    <td valign="top">
      <b>Find communities</b><br>
      Browse the public directory of servers and bots, or join with one invite
      link. Listing your own server is up to you.
    </td>
  </tr>
</table>

<p align="center">
  <img src=".github/assets/app-voice.png" width="880" alt="A Rift voice channel with three people in the call">
</p>

## Feature support by platform

What each version of Rift can do today. macOS is built and being tested, not
released yet; there is no iPhone app yet.

**Chat and calls**

| | Windows | Linux | Android | Web | macOS |
|:--|:--|:--|:--|:--|:--|
| Text, DMs, files, voice messages | Yes | Yes | Yes | Yes | Coming |
| End-to-end encryption | Yes | Yes | Yes | Yes | Coming |
| Voice calls and camera | Yes | Yes | Yes | Yes | Coming |
| Hide your voice from someone | Yes | Yes | Yes | Yes | Coming |
| Soundboard | Yes | Yes | Yes | Yes | Coming |
| Notifications | Yes | Yes | Yes, also when Rift is closed | While the tab is open | Coming |

**Screen sharing**

| | Windows | Linux | Android | Web | macOS |
|:--|:--|:--|:--|:--|:--|
| What you can share | A window or a screen | A window or a screen | The whole screen | A tab, window or screen | Coming: a window or a screen |
| Encoded on | The GPU: NVENC, AMF or Quick Sync | The GPU: NVENC or VAAPI | The phone's hardware encoder | The browser | Coming: VideoToolbox |
| Codecs sent | GPU: H264, H265. CPU: VP9, VP8 | GPU: H264, H265 (no H265 under X11). CPU: VP9, VP8 | Hardware: H264. Also VP9, VP8 | VP9, VP8, and H264 where the browser has a hardware encoder | Coming: GPU: H264, H265. CPU: VP9, VP8 |
| With no GPU encoder | VP9, VP8 | VP9, VP8 | VP8, VP9 | VP9, VP8 | Coming: VP9, VP8 |
| Highest quality¹ | 4K at 60 fps, or 1440p at 120 fps | 4K at 60 fps, or 1440p at 120 fps | The screen's resolution, up to 60 fps (120 on a 120 Hz screen) | 4K at 60 fps | Coming: as on Windows, up to the display's refresh rate |
| Watching decodes on² | GPU (D3D11): H264, H265, VP9. CPU: VP8 | Wayland, GPU (VAAPI or NVDEC): H264, H265, VP9, and VP8 except on AMD. X11, CPU: VP9, VP8 | Hardware: H264, and H265 where the phone has a decoder. Also VP9, VP8 | The browser: H264, VP9, VP8 | Coming: GPU (VideoToolbox): H264, H265. CPU: VP9, VP8 |
| The share's sound | The window's app, or everything but Rift | The window's app (Rift matches it, you confirm), or everything but Rift | None yet | Chrome: a tab's sound (mono) | Coming: the window's app, or everything but Rift |
| Share an app's sound with no picture | Yes | Yes | No | No | No |
| Switch what you're sharing without stopping | Yes | Yes | No | No | Coming |

**Voice tools**

| | Windows | Linux | Android | Web | macOS |
|:--|:--|:--|:--|:--|:--|
| Noise suppression | Standard, RNNoise, DPDFNet | Standard, RNNoise, DPDFNet | Standard | Standard (the browser's) | Coming: Standard, RNNoise, DPDFNet |
| Push-to-talk in any app | Yes: keys and mouse buttons | Yes, through the desktop's shortcut portal (GNOME 48+, KDE Plasma, Hyprland)³ | No | No | Coming (needs Input Monitoring) |
| Mute, deafen, leave and clip keys in any app | Yes | Yes, as push-to-talk³ | No | No | Coming |
| Call clips (save the last minutes of a call) | Yes | Yes | No | No | Coming |
| Calls, streams and Rift's sounds on separate outputs | Yes | Yes | No | No | Coming |

**The app**

| | Windows | Linux | Android | Web | macOS |
|:--|:--|:--|:--|:--|:--|
| Install | Installer (`.exe`) | AppImage, or `.tar.gz` | Google Play, or APK | [web.joinrift.app](https://web.joinrift.app) | Coming: Apple Silicon, macOS 15+ |
| Updates itself | Yes | The AppImage does | Through Google Play | Always current | Coming |
| Tray, start minimized, start at login | Yes | Yes (GNOME needs the AppIndicator extension for the tray) | — | — | Coming |
| Blurs sensitive pictures and videos on your device | Yes | Yes | Yes | Pictures; videos not yet verified | Coming |

<sub>
¹ The highest the share dialog offers. The largest shares measured so far are 3840×1080 at 120 fps and 4096×1152 at 60.<br>
² A share goes out once, in the best codec everyone watching can play (H265, then H264, VP9, VP8). It steps down while someone who can't play it watches, and climbs back 30 seconds after they stop. Linux under X11, and Windows without a GPU decoder, decode on the CPU and play VP9 and VP8 only, so H264 and H265 shares step down to VP9 for them, and they share in H264 at most. On a laptop with two GPUs, watching decodes on the one drawing the screen.<br>
³ Without a portal (XFCE, for example), the keys work only while Rift is focused. A mouse button works only over Rift's window.<br>
Checked against <a href="TESTING.md">TESTING.md</a> and <a href="CALLS.md">CALLS.md</a>, Dec 2 2026. Not yet tested: Safari, and Quick Sync's H265 on Windows.
</sub>

## How it fits together

```mermaid
flowchart LR
    A["Your app"] -- "sealed messages and calls" --> S[("A server you run")]
    B["A friend's app"] -- "sealed messages and calls" --> S
    A -. "accounts · backup · directory · push" .-> C["Rift central"]

    classDef app fill:#12132A,stroke:#7B83FF,color:#F4F4F8
    classDef server fill:#14141A,stroke:#9BA3FF,color:#F4F4F8
    classDef central fill:#0F0F14,stroke:#63636E,color:#C6C7CF,stroke-dasharray:4 3
    class A,B app
    class S server
    class C central
```

| Piece | Where | What it does |
|:--|:--|:--|
| **The app** | this repository | Holds your identity: one seed on your device, backed up only if you choose, and encrypted before it leaves. |
| **A server** | [`rift-self-host`](https://github.com/awais-amjed/rift-self-host) | Yours, or a friend's. Stores ciphertext it cannot open and enforces who may do what. |
| **Central** | [`rift-central`](https://github.com/awais-amjed/rift-central) | The one shared piece: accounts and encrypted backups, the server and bot directories, and the relay that wakes phones. It never sees a server's messages. |

## Building it

You need [Flutter](https://docs.flutter.dev/get-started/install) (stable,
3.50 or newer) and a [Rust](https://rustup.rs) toolchain.

```bash
flutter pub get
flutter run -d linux        # or windows, android, chrome
```

The Rust crate builds itself through `flutter_rust_bridge` and Cargokit on the
first run; `build_rust_local.sh` builds it by hand.
`scripts/package_linux.sh` builds the release archive the way the release
workflow does. A Mac build is different: its Rust library is cross-compiled
on Linux and the Mac only runs Flutter and Xcode (`scripts/macos/README.md`),
while a release's is built on CI's Mac (`scripts/build_macos.sh`) and signed
with Rift's own certificate on the release manager's machine
([`RELEASING.md`](RELEASING.md), *The Mac app*).

<details>
<summary><b>Linux build dependencies</b></summary>
<br>

You need clang 21 or newer, because the WebRTC library refuses an older one,
and these development packages:

```bash
# Debian and Ubuntu. 24.04 ships clang 18: take clang-21 from apt.llvm.org,
# and build with CC=clang-21 CXX=clang++-21.
sudo apt install cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libpulse-dev libva-dev libdrm-dev \
  libpipewire-0.3-dev libegl-dev libgbm-dev libgles-dev libayatana-appindicator3-dev

# Arch
sudo pacman -S clang cmake ninja gtk3 libsecret gstreamer gst-plugins-base \
  libpulse libva libdrm pipewire mesa libayatana-appindicator
```

</details>

### Tests

```bash
flutter analyze
flutter test                 # pure logic, crypto and layout invariants
./scripts/style_check.sh     # size budgets, lazy lists, literals, layering
```

The databases have their own suites in the server repositories. Anything that
needs a live server — realtime delivery, key distribution, calls, layout at a
width — is driven by hand; [`TESTING.md`](TESTING.md) records what has been
checked and how to drive each client.

## Documentation

| Document | For |
|:--|:--|
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | the shape of the system, and the decisions behind it |
| [`CALLS.md`](CALLS.md) | how calls and screen shares work underneath, and the measurements behind them |
| [`WIRE.md`](WIRE.md) | the exact formats a second implementation must match |
| [`BOTS.md`](BOTS.md) | what a bot may see, hear and say |
| [`TESTING.md`](TESTING.md) | what has been verified live, what has not, and how to drive the app |
| [`AGENTS.md`](AGENTS.md) | the conventions this codebase follows |
| [`CODE_STYLE.md`](CODE_STYLE.md) | size budgets, one widget per file, where constants live |
| [`RELEASING.md`](RELEASING.md) | how a release is made, signed and published, the Mac's included |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | reporting a bug, and sending a change |

What a client may call on a server, and over which transport, is `API.md` in
`rift-self-host`. Running a server is covered by the
[self-hosting guide](https://docs.joinrift.app/).

## Related repositories

Clone them side by side: `tool/gen_wire_vectors.dart` writes each bot SDK's
copy of the wire contract, and the docs refer to the others by name.

| Repository | What it is | Who runs it | Licence |
|:--|:--|:--|:--|
| **`rift`** | this: the app | — | GPL-3.0 |
| [`rift-self-host`](https://github.com/awais-amjed/rift-self-host) | a server's schema, endpoints and console | anyone | AGPL-3.0 |
| [`rift-central`](https://github.com/awais-amjed/rift-central) | accounts, the server and bot directories, the push relay | the project | AGPL-3.0 |
| [`rift-bot-sdk-node`](https://github.com/awais-amjed/rift-bot-sdk-node) | the TypeScript bot SDK | bot authors | Apache-2.0 |
| [`rift-bot-sdk-rust`](https://github.com/awais-amjed/rift-bot-sdk-rust) | the Rust bot SDK | bot authors | Apache-2.0 |

## Licence

[GPL-3.0](LICENSE). Third-party notices ship with the app in
[`assets/licenses/`](assets/licenses/).

<br>

<p align="center">
  <sub><a href="https://joinrift.app">joinrift.app</a> · <a href="https://docs.joinrift.app">docs</a> · <a href="https://github.com/awais-amjed/rift/issues">report a bug</a></sub>
</p>
