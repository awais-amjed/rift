<p align="center">
  <img src="assets/brand/rift-mark.svg" width="88" alt="Rift">
</p>

<h1 align="center">Rift</h1>

<p align="center">
  <b>Your own place to talk. Nobody else's.</b><br>
  Chat, voice, video and screen sharing — end-to-end encrypted, on servers you run.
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
      <h3>Encrypted on your device</h3>
      Messages, files, voice notes and calls are sealed and signed before they
      leave. The server stores ciphertext and never holds a key that opens it.
    </td>
    <td width="33%" valign="top">
      <h3>On a server you run</h3>
      A spare PC or a small VPS. From a group of friends to a community of
      thousands — the same server scales with the machine you give it.
    </td>
    <td width="33%" valign="top">
      <h3>Open, all the way down</h3>
      The app, the server, the shared service and the bot SDKs. Read it, run
      it, change it — and check the encryption for yourself.
    </td>
  </tr>
</table>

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
  the public ones.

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
      End-to-end encrypted messages, files and calls, on a server you run or a
      friend's, and open source in every part.
    </td>
    <td width="50%" valign="top">
      <b>Screen sharing made for games</b><br>
      Up to 4K, or 120 fps at 1440p, encoded on your graphics card (NVIDIA, AMD
      or Intel) in H264 or H265. Share a game window or your whole screen, with
      its sound.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <b>A clear voice, hands on the game</b><br>
      Noise suppression runs on your own computer, up to DPDFNet's neural model.
      Push-to-talk and the mute, deafen and leave keys work while a game is in
      front.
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
