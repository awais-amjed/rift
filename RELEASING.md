# Releasing

A release is a version tag pushed to Forgejo. In short:

```bash
scripts/release.sh 1.0.3          # sets the version, commits, tags; opens an editor for the notes
git push origin HEAD v1.0.3       # the tag starts the build
scripts/sign_release.sh v1.0.3    # once it is published: lets installed copies update to it,
                                  # and signs and publishes the Android and Mac apps
```

The version lives in one place, `pubspec.yaml`: in `1.0.3+4`, `1.0.3` is the
version people see and `4` a build number that only goes up.
`scripts/release.sh 1.0.3` moves both, commits, and tags `v1.0.3` with the
release notes as the tag's message. A version with a `-` (`1.1.0-beta.1`) is a
pre-release.

The tag, pushed to Forgejo, reaches the GitHub mirror, where
`.github/workflows/release.yml` builds the release and publishes it as a
GitHub Release (a pre-release is not marked latest). Velopack's `vpk` packs
each platform (`scripts/vpk_pack.sh`):

- `Rift-<version>-windows-x64-setup.exe`, the installer. It puts Rift in the
  person's own folder (`%LocalAppData%\CodingFries.Rift`), with no
  administrator prompt. It is not signed yet, so SmartScreen warns before it
  runs — once: an update is downloaded by Rift, not a browser, and is not
  checked.
- `rift-<version>-linux-x64.AppImage`, the one file to download and run. Its
  runtime carries its own FUSE, so it needs only `fusermount`, which nearly
  every system has.
- `CodingFries.Rift-<version>[-linux]-full.nupkg` and `-delta.nupkg`, the
  update packages, and `releases.win.json` / `releases.linux.json`, the feeds
  installed copies read. The delta is made against the newest release of the
  same kind (a pre-release for a pre-release), fetched first.
- `rift-<version>-linux-x64.tar.gz`, the bundle to unpack and run, which
  cannot update itself. It is built
  on Ubuntu 24.04 and needs that system's glibc, 2.39, or newer: Debian 13,
  Fedora 40, Mint 22 and the rolling distributions. It cannot be built lower:
  the image classifier's prebuilt runtime needs glibc 2.38, and an older
  system would start the app and lose the sensitive-image check without
  saying so. It uses GTK 3, libsecret, GStreamer, PulseAudio (PipeWire's
  stands in) and Ayatana AppIndicator from the system.
- `rift-<version>-android.apk`, the APK the website offers, holding both ARM
  ABIs so nobody has to pick one; `rift-<version>-android-<abi>.apk` for
  arm64-v8a, armeabi-v7a and x86_64, for whoever knows which they need; and
  `rift-<version>-android.aab`, the app bundle Google Play takes, with all
  three. Built by `scripts/build_android.sh`, every APK with the same
  versionCode, so any of them updates any other and Play's build updates
  them all. These are not published by the workflow: it has no keystore, so
  Gradle signs them with the debug key, and they wait with the run until
  `scripts/sign_release.sh` signs them (below). An APK does not update
  itself; Play installs are updated by Play. The build writes
  `android/app/google-services.json` from the `GOOGLE_SERVICES_JSON` secret
  (the file, base64), since the file is gitignored and the Google services
  plugin will not build without it.

- `rift-<version>-macos-arm64.zip`, `Rift.app` for Apple Silicon Macs on
  macOS 15 or newer, and its update packages and feed
  (`CodingFries.Rift-<version>-osx-full.nupkg`, `-osx-delta.nupkg`,
  `releases.osx.json`). Not published by the workflow either: CI's Mac
  builds and packs the app (`scripts/build_macos.sh`, `scripts/vpk_pack.sh
  osx`) but holds no certificate, so the app waits with the run, unsigned,
  until `scripts/sign_release.sh` signs it and publishes all four (*The Mac
  app*, below). Before that the workflow starts the packed app on macOS 15
  and 26 (`macos-smoke`; 15 is Rift's oldest) and fails if it quits within 20 seconds or has not
  opened its log by then. Publishing does not wait for the Mac's two jobs, so
  a Mac that fails holds back no other platform; `scripts/sign_release.sh`
  signs the Mac build only once both have passed.

Not published, and kept with the run for as long as GitHub keeps a run's
artifacts: `windows-symbols`, the FFmpeg library's linker map
(`rift_ffenc.map`), the same for Ceva's runtime for DPDFNet
(`rift_dpdfnet.map`) and the Rust library's PDB from that exact build. A crash in
someone's log gives offsets into those libraries (`ARCHITECTURE.md` §9), and
only the same build's map or PDB turns them into function names, so download
it from the release's run when a report needs it.

Run by hand from the Actions tab, the workflow builds the same files and keeps
them with the run instead of publishing anything. It was first run that way on
Oct 3 2026, before Velopack: both files built (Linux in 16 minutes, Windows in
31), and the Linux archive started on Manjaro.

## Signing a release

A feed is published unsigned, and an installed copy ignores a feed without
a valid signature, so nobody is offered a release until it is signed (see
`ARCHITECTURE.md` §8). Once the workflow has published it:

```bash
scripts/sign_release.sh v1.0.3
```

Run it from a checkout of that tag (`git fetch --tags && git checkout v1.0.3`)
or newer: it refuses an older one, whose copy of the script may not know a
step or a place to post added since.

It shows what each feed offers, asks, signs with the release key from the
system keyring, checks the signature and uploads `releases.<channel>.json.sig`
beside the feed. It needs `gh` signed in to the GitHub account.

It signs the Android build in the same pass. It downloads the APKs and the
bundle from the release's workflow run, signs them with the keystore that
`android/key.properties` names (a symlink to where the keystore lives),
attaches the APKs to the release, and leaves the bundle in `build/release/`
for Google Play. If the run kept them but they will not download, it stops before
signing anything; run it again. It finds `apksigner` in the newest Android build tools and the
JDK Flutter uses. On Play this key is only the upload key: Play signs what
it installs with an app signing key Google generated at the first upload.
So a Play install and a GitHub APK cannot update one another (moving
between them means uninstalling), and `assetlinks.json` in `rift-website`
names both fingerprints. Play allows an app signing key upgrade once a year,
from Oct 17 2027 for this app, which could move Play to this key.

Given what Play shows under "What's new", it puts the bundle on Play too
(`scripts/play_upload.sh`): a beta on open testing, where it reaches the
testers once Google has reviewed it, and a release on production as a draft,
to be sent for review in Play Console by hand, since that one reaches
everybody. The notes are plain English text of at most 500 characters,
written for Android, and are checked before anything is signed:

```bash
scripts/sign_release.sh v1.0.3 --play-notes play-notes.txt
```

It signs in as a Google service account invited in Play Console's Users and
permissions with leave to release Rift, whose JSON key is kept in the keyring:

```bash
secret-tool store --label='Rift Play upload' service rift-play-upload < key.json
```

`scripts/play_upload.sh check` signs in and lists what each track holds,
changing nothing (first run Oct 24 2026; no bundle uploaded through it yet).
Without `--play-notes` the bundle is left for a manual upload.

It signs the Mac app in the same pass, before Android (*The Mac app*,
below). It waits for the release's run to finish, since publishing does not
wait for the Mac, and stops if it cannot ask GitHub about the run rather than
reading that as "no build". Run again, after a failure on the way, it signs
everything else again but leaves a Mac release alone once its feed's
signature is up: signed again, the package's bytes would change under the
same names (`rcodesign` stamps a new time), and a Mac that took the first
copy would be offered a delta made from the second. To sign it again anyway,
delete `releases.osx.json.sig` from the release first.

Then it posts the release notes, betas too, to a Rift channel through a
webhook, since signing is when people can have the release. The webhook's URL
is kept in the keyring, as it holds the webhook's secret:

```bash
secret-tool store --label='Rift release webhook' service rift-release-webhook
```

The same plain-text notes go to the Rift Lobby's #announcements through its own
webhook (from Dec 1 2026):

```bash
secret-tool store --label='Rift Lobby webhook' service rift-lobby-webhook
```

It posts the same notes to a Discord channel through that channel's webhook,
kept the same way:

```bash
secret-tool store --label='Rift Discord webhook' service rift-discord-webhook
```

Discord draws markdown, so its copy keeps the notes' bold and code, pings
nobody and shows no link previews. A webhook missing from the keyring is
skipped. `scripts/sign_release.sh --announce v1.0.3` posts a release's
announcement on its own, and `--announce v1.0.3 discord` (or `rift`, or `lobby`) to one
place only. First posted to Discord with 1.5.0-beta.11 (Oct 17 2026).

The key was made once with `scripts/release_key.sh generate` (Oct 6 2026). Its
public half is in `RELEASE_KEYS` in `rust/src/updater/signature.rs`. If the
key is lost, no installed copy can be updated again without a reinstall, so
keep an offline backup: `scripts/release_key.sh export <file>` seals it with a
passphrase, and `import` puts it back in a keyring.

## The Mac app

A Mac release is signed with Rift's own certificate, never Apple's (there is
no Apple account) and never ad hoc. macOS ties the keychain items holding a
person's seed, and Rift's microphone, camera and screen-recording
permissions, to the certificate an app is signed with, so every release must
be signed with the same one, or an update would come up without either. The
certificate is the release manager's alone, kept in the keyring beside the
release key (`scripts/mac_release_cert.sh`); CI never sees it. So:

1. The workflow's `macos` job builds the Rust library natively on CI's Mac
   (through `scripts/macos/build_rust.sh`, which checks the library as it
   does on Linux), builds `Rift.app` (bundle id `com.codingfries.rift`,
   signed ad hoc), and packs it with `vpk` unsigned: Velopack's `UpdateMac`
   and `sq.version` go into the app, and out come a full package and the
   feed. No delta, since one made here would rebuild the unsigned app.
2. `macos-smoke` opens that app on macOS 15 and 26. It cannot sign in; it
   catches an app that will not start there. 15 is the oldest macOS Rift
   supports.
3. `scripts/sign_release.sh` downloads the package and feed from the run,
   checks that the certificate in the keyring is one the release pins in
   `macos/release_certificate.sha256`, and stops before signing anything if
   not. Then it unpacks the app, signs it with `rcodesign` (which runs on
   Linux) with a designated requirement naming that certificate, packs the
   package again around the signed app (keeping vpk's own files byte for
   byte, `scripts/mac_package.py`), makes the download zip, and makes the
   delta with `vpk delta generate` from the newest earlier release that has
   a signed Mac feed (a full release for a full release, any for a
   pre-release, as `vpk` picks it for the other platforms). It uploads the packages, the zip and the
   feed, signs the feed like the others, and uploads the signature last.

Velopack packs a signed app, and signing changes every binary and the seal
over the bundle, so on the Mac signing comes before the package is final:
vpk adds its files, the laptop signs, and only then are the package, the
delta, the zip and the feed's digests made. `vpk` cannot pack for the Mac on
Linux (with `[osx]` it offers only `bundle`, `download`, `upload` and
`delta`), which is why the first half runs on CI's Mac.

A dev build never reaches a feed: it is Rift Dev (`com.codingfries.rift.dev`,
`scripts/macos/README.md`), signed with the dev certificate on the Mac. CI's
build stops unless it built `com.codingfries.rift`, `scripts/mac_package.py`
refuses a package whose app is anything else or lacks vpk's files, and
`scripts/mac_release_cert.sh` signs nothing else.

It needs, besides `gh`: `rcodesign` (`cargo install --locked apple-codesign`,
0.29; `RCODESIGN` names it when it is not on the `PATH`), and `vpk` with .NET,
as for packing (`dotnet tool install -g vpk --version <VPK_VERSION in
release.yml>`). `rcodesign` stamps each signature with Apple's public
timestamp server.

The download is a zip, not a `.pkg` or `.dmg`: a `.pkg` would have to be
rebuilt after signing, which needs Apple's own tools. joinrift.app says how to
open it the first time: macOS warns about any app Apple has not notarized,
and **Open Anyway** in System Settings → Privacy & Security lets it in once.
Rift must be moved into Applications before it is opened, or macOS runs it
from a read-only copy that cannot update itself (Settings says so). An update
is downloaded by Rift, not a browser, so Gatekeeper does not ask again; with
no Apple team the keychain asks for the login password after each update,
once for each item Rift reads: at the start, for the seed, and again the first
time it reads another, as a backup export does (seen Dec 7 2026;
`docs/macos/DESIGN.md`). Cancelled, Rift says it needs the password.

Tried on Linux (Dec 1 2026): the signing, repacking, zip, delta and feed, on
a throwaway app holding a framework with its symlinks and a throwaway
certificate (`--mac`, below); `rcodesign verify` passed for every binary after
unpacking both the package (as Velopack does) and the zip (as `ditto` does),
and `vpk delta patch` rebuilt the signed package exactly. Driven on a Mac
(Dec 2 2026, `TESTING.md`): release builds packed by `vpk` there and signed
the same way with a throwaway certificate passed `codesign --verify --deep
--strict`, and an installed copy updated itself through a full package and
then a delta, keeping its microphone permission. Not yet run: the workflow's
`macos` and `macos-smoke` jobs, and a release signed with the real
certificate.

Applications means the one on the startup disk: Velopack moves the new
version in from its cache in the home folder, and a rename cannot cross
drives. A Rift kept on another drive failed to update and opened the old
version again (seen Dec 2 2026), so it no longer tries, nor applies a package
another copy left at its start: Settings says to move it into Applications,
as for the read-only copy. A copy the account cannot replace (put in
`/Applications` by an administrator, for a standard account) should ask for
an administrator's password instead: Velopack's `UpdateMac` swaps the app in,
and on a permission error asks and moves it with `osascript … with
administrator privileges` (read in Velopack's `apply_osx_impl.rs`, Dec 5
2026). From `/Applications` on an administrator's account the same packages
updated in place, full then delta, with no password asked (Dec 5 2026,
`TESTING.md`); a standard account's is not driven.

### Once, before the first Mac release

- **The certificate.** `scripts/mac_release_cert.sh generate` makes it
  (RSA 3072, twenty years, self-signed) into the keyring and prints its
  SHA-256. Put that line in `macos/release_certificate.sha256` and commit it,
  then back it up: `scripts/mac_release_cert.sh export <file>` seals the key
  with a passphrase (`import` puts it back). Lost, it means every Mac copy
  must be reinstalled and asks for its permissions again; leaked, it lets
  anyone make an app macOS treats as Rift: it has Rift's microphone, camera
  and screen-recording permissions, and the keychain's password prompt for
  Rift's seed looks like the one after any update. Made, pinned and backed
  up Dec 7 2026.
- **LiveKit's WebRTC for the Mac.** CI builds the Rust library on LiveKit's
  WebRTC with its Objective-C classes prefixed `LK` (`scripts/macos/README.md`).
  `MACOS_WEBRTC_URL` and `MACOS_WEBRTC_SHA256` at the top of `release.yml`
  name the zip on the LiveKit fork's release
  `rift-libwebrtc-lk-mac-arm64-a545de45`, which the fork's `WebRTC builds`
  workflow made on its branch `rift-webrtc-mac-lk` (published Dec 6 2026: the
  same zip the Mac builds had been tested on since Dec 1). Only a new WebRTC
  needs another: run that workflow (a push to the branch, or a `webrtc-*` tag
  there, which drafts a release with the zip), publish its zip as a release,
  and set both again. A workflow artifact would expire; a release's file does
  not.
- **ONNX Runtime for the Mac.** DPDFNet, the default noise model, runs on the
  Mac only on ONNX Runtime, which Rift downloads from the `models` release
  (`ModelCatalog.onnxRuntime`). `scripts/upload_models.sh --upload` adds
  `libonnxruntime.osx-arm64.<version>.dylib` there (1.28.0 went up Dec 5
  2026; again only for a new version). Missed, every Mac says "Model didn't
  download" and falls back at its first start.
- **The Mac build in CI.** The `macos` and `macos-smoke` jobs first passed
  on Dec 6 2026, the workflow run by hand on `macos` (`TESTING.md`). After a
  change to the Mac build, run it by hand again before counting on a tag.
  A hand run packs the version in `pubspec.yaml`, and Velopack refuses a
  version its channel already holds: on a released version Linux and
  Windows fail at packing (so will the Mac, once it has releases of its
  own), and the steps before it still show whether the build works.

### Trying a Mac build before publishing it

`scripts/sign_release.sh --mac DIR [BASE]` signs a Mac build the way a release
is, in a folder holding the workflow's `macos` artifact (download it from a
run started by hand), with a delta from the full package `BASE` if given,
publishing nothing. `RIFT_MAC_SIGNING_FILE` names a test certificate's PEM
(key and certificate) instead of the keyring's. Then `--dir DIR` signs its
feed, and an installed copy started with `RIFT_UPDATE_FEED` set to that
folder, served over HTTP, updates from it as on Linux (below).

## Trying an update before publishing it

Installed copies read GitHub unless `RIFT_UPDATE_FEED` names a folder served
over HTTP, whose feeds must be signed all the same:

```bash
VERSION=1.5.0-test.1 scripts/vpk_pack.sh linux build/linux/x64/release/bundle
# install build/release/rift-1.5.0-test.1-linux-x64.AppImage, then pack a
# newer version into a folder, sign it, serve it:
scripts/sign_release.sh --dir <folder>
python3 -m http.server -d <folder> 8765
RIFT_UPDATE_FEED=http://127.0.0.1:8765 ./Rift.AppImage
```

## The move from the old installer

Releases before Velopack were Inno Setup installers into `C:\Program Files\Rift`,
which cannot update themselves: each person installs the first Velopack
release by hand. Its first start finds the old copy (its uninstall key,
`919df387-…_is1`) and runs the old uninstaller behind one administrator
prompt, before it registers the `rift://` scheme and notifications again. A
refused prompt is remembered and not asked again. Settings and servers live in
`%AppData%`, which neither install owns, so they carry over.

## The web app

The web app is on Cloudflare Pages, on the joinrift.app account: a release at
`web.joinrift.app` (the Pages project `rift-web`), a pre-release at
`beta-web.joinrift.app` (`rift-web-beta`), so a beta never reaches the people
using the web app. Pages cannot build Flutter, so `release.yml` builds it
(`scripts/build_web.sh`), attaches `rift-<version>-web.zip` to the release for
whoever hosts their own copy, and once the release is published deploys it to
the project its version belongs to. It needs two secrets on the GitHub mirror:
`CLOUDFLARE_API_TOKEN`, a token that may edit Pages and nothing else, and
`CLOUDFLARE_ACCOUNT_ID`. Unlike the desktop feeds it is not signed: it is live
the moment the run ends.

To deploy by hand, from a clean checkout of a commit that has been pushed, so
the deployment names it:

```bash
scripts/build_web.sh
wrangler pages deploy build/web --project-name rift-web --branch production
```

with `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` set.

Flutter's file names carry no version, so browsers must ask for each file
again or a deploy reaches them half at a time. `web/_headers` (copied into the
build) says so, but on the joinrift.app zone the Browser Cache TTL replaces it
with four hours for `.js` and `.wasm`. A response-header Transform Rule on the
zone, "web app: revalidate every file", sets `Cache-Control: no-cache` for
both hosts after it. The workflow checks it after each deploy, and fails if
`https://<host>/main.dart.js` is served without `no-cache`.
