"""The Mac release's files, rebuilt around an app signed on the laptop.

CI's Mac packs Rift with vpk unsigned, since it holds no certificate
(RELEASING.md). scripts/sign_release.sh then signs the app inside that package
with the release certificate (scripts/mac_release_cert.sh) and needs, around
the signed app, what vpk would have made from it. This makes those:

  unpack NUPKG APP VERSION    the app inside a vpk full package, checked
  pack NUPKG APP OUT          that package again, around a signed APP
  zip APP OUT                 the download: Rift.app in a zip
  feed FEED VERSION FULL [DELTA]   the feed's entries for this version
  base LISTING TAG            the release to make the delta from, if any
  requirement ID SHA1 OUT     a designated requirement, compiled

Run with python3 -I. No third-party modules.

A Velopack package holds the app's files under lib/app/, a symlink as a file
"<name>.__symlink" holding its target (velopack's bundle.rs), and macOS bundles
are full of them (Versions/Current in every framework): a copy that loses one
breaks the signature. Everything outside lib/app/ (the nuspec, OPC files) is
kept byte for byte from vpk's package.
"""

import hashlib
import json
import os
import plistlib
import re
import stat
import struct
import sys
import zipfile

PACKAGE_ID = "CodingFries.Rift"
BUNDLE_ID = "com.codingfries.rift"
EXECUTABLE = "RiftChat"
# What vpk names as the package's program: the executable's path in the app
# (Velopack 1.2.161 on macOS 27.2, Dec 2 2026).
MAIN_EXE = "Contents/MacOS/" + EXECUTABLE
CHANNEL = "osx"
LIB = "lib/app/"
SYMLINK = ".__symlink"
# vpk's own entries carry this date; the same keeps a package reproducible.
EPOCH = (1980, 1, 1, 0, 0, 0)
MACHO = {
    b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe",  # 64- and 32-bit, little-endian
    b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf",  # universal
}


def fail(message):
    sys.exit(message)


def is_macho(path):
    with open(path, "rb") as f:
        return f.read(4) in MACHO


# ── unpack ──────────────────────────────────────────────


def unpack(nupkg, app, version):
    """Rebuilds the app vpk packed, real symlinks and all, and checks it is a
    release of Rift for this version: never a dev build, never another app."""
    if os.path.exists(app):
        fail(f"{app} is already there")
    links = []
    with zipfile.ZipFile(nupkg) as z:
        for info in z.infolist():
            name = info.filename
            if not name.startswith(LIB) or name.endswith("/"):
                continue
            rel = name[len(LIB):]
            if ".." in rel.split("/") or rel.startswith("/"):
                fail(f"{nupkg} holds a path outside the app: {name}")
            if rel.endswith(SYMLINK):
                links.append((rel[: -len(SYMLINK)], z.read(info).decode().rstrip("/")))
                continue
            path = os.path.join(app, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(z.read(info))
            mode = (info.external_attr >> 16) & 0o7777
            if is_macho(path):
                mode |= 0o755
            os.chmod(path, mode or 0o644)
        nuspec = [i for i in z.namelist() if i.endswith(".nuspec") and "/" not in i]
        if len(nuspec) != 1:
            fail(f"{nupkg} has no nuspec at its root")
        check_manifest(z.read(nuspec[0]).decode(), version, nuspec[0])
    for rel, target in links:
        if target.startswith("/") or ".." in os.path.normpath(
            os.path.join(os.path.dirname(rel), target)
        ).split(os.sep):
            fail(f"{nupkg}: the symlink {rel} leaves the app ({target})")
        path = os.path.join(app, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        os.symlink(target, path)
    check_app(app, version)
    print(f"  {os.path.basename(nupkg)}: {BUNDLE_ID} {version}, {len(links)} symlinks")


def check_manifest(text, version, where):
    def field(tag):
        m = re.search(rf"<{tag}>([^<]*)</{tag}>", text)
        return m.group(1) if m else None

    want = {"id": PACKAGE_ID, "version": version, "channel": CHANNEL, "mainExe": MAIN_EXE}
    for tag, value in want.items():
        if field(tag) != value:
            fail(f"{where}: <{tag}> is {field(tag)!r}, not {value!r}")


def bundle_version(version):
    """The version as Flutter writes it into a Mac app's Info.plist, which
    takes only digits and dots: 2.2.0-beta.14 is 2.2.0.14 there."""
    return re.sub(r"[^\d.]", "", version)


def check_app(app, version):
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        info = plistlib.load(f)
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        fail(f"the app is {info.get('CFBundleIdentifier')!r}, not {BUNDLE_ID}: a dev build?")
    if info.get("CFBundleExecutable") != EXECUTABLE:
        fail(f"the app's executable is {info.get('CFBundleExecutable')!r}, not {EXECUTABLE}")
    if info.get("CFBundleShortVersionString") != bundle_version(version):
        fail(f"the app is version {info.get('CFBundleShortVersionString')!r}, not {version}")
    macos = os.path.join(app, "Contents", "MacOS")
    if not is_macho(os.path.join(macos, "UpdateMac")):
        fail("the app has no Velopack UpdateMac: not packed by vpk")
    for place in (macos, os.path.join(app, "Contents", "Resources")):
        manifest = os.path.join(place, "sq.version")
        if os.path.isfile(manifest):
            with open(manifest) as f:
                check_manifest(f.read(), version, "sq.version")
            return
    fail("the app has no sq.version: not packed by vpk")


# ── pack and zip ────────────────────────────────────────


def app_entries(app):
    """Every file and symlink under `app`, by relative path, sorted. Folders
    are left out: Velopack skips them, and a signature seals none."""
    found = []
    for root, dirs, files in os.walk(app):
        dirs.sort()
        for name in sorted(files + [d for d in dirs if os.path.islink(os.path.join(root, d))]):
            path = os.path.join(root, name)
            found.append((os.path.relpath(path, app), path))
    return sorted(found)


def file_info(name, path):
    info = zipfile.ZipInfo(name, EPOCH)
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 3  # Unix, so the mode below is read
    info.external_attr = (stat.S_IFREG | (os.stat(path).st_mode & 0o7777)) << 16
    return info


def pack(nupkg, app, out):
    """vpk's package with lib/app/ swapped for the signed app's files."""
    with zipfile.ZipFile(nupkg) as src, zipfile.ZipFile(out, "x") as dst:
        written = False
        for info in src.infolist():
            if info.filename.startswith(LIB):
                if not written:
                    for rel, path in app_entries(app):
                        if os.path.islink(path):
                            link = zipfile.ZipInfo(LIB + rel + SYMLINK, EPOCH)
                            link.compress_type = zipfile.ZIP_DEFLATED
                            dst.writestr(link, os.readlink(path))
                        else:
                            with open(path, "rb") as f:
                                dst.writestr(file_info(LIB + rel, path), f.read())
                    written = True
                continue
            dst.writestr(info, src.read(info))
        if not written:
            fail(f"{nupkg} holds no {LIB}")
    print(f"  {os.path.basename(out)}: {os.path.getsize(out)} bytes")


def zip_app(app, out):
    """The download: Rift.app at the top, symlinks kept as symlinks, which
    Archive Utility and ditto restore. A copy in their place would break the
    signature of every framework."""
    top = os.path.basename(os.path.normpath(app))
    with zipfile.ZipFile(out, "x", zipfile.ZIP_DEFLATED) as z:
        for rel, path in app_entries(app):
            name = f"{top}/{rel}"
            if os.path.islink(path):
                info = zipfile.ZipInfo(name, EPOCH)
                info.create_system = 3
                info.external_attr = (stat.S_IFLNK | 0o755) << 16
                z.writestr(info, os.readlink(path))
            else:
                with open(path, "rb") as f:
                    z.writestr(file_info(name, path), f.read())
    print(f"  {os.path.basename(out)}: {os.path.getsize(out)} bytes")


# ── feed ────────────────────────────────────────────────


def digests(path):
    sha1, sha256 = hashlib.sha1(), hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            sha1.update(block)
            sha256.update(block)
    return sha1.hexdigest().upper(), sha256.hexdigest().upper(), os.path.getsize(path)


def feed(path, version, full, delta=None):
    """This version's entries rewritten for the signed files: the full
    package's digests, and the delta made on the laptop (vpk's, made from an
    unsigned app, would not rebuild the signed one)."""
    with open(path) as f:
        assets = json.load(f)["Assets"]
    mine = [a for a in assets if a.get("Version") == version and a.get("Type") == "Full"]
    if len(mine) != 1 or mine[0].get("PackageId") != PACKAGE_ID:
        fail(f"{path} lists no single full {PACKAGE_ID} {version}")
    entry = mine[0]
    sha1, sha256, size = digests(full)
    entry.update(FileName=os.path.basename(full), SHA1=sha1, SHA256=sha256, Size=size)
    out = [a for a in assets if a.get("Version") != version]
    rows = [entry]
    if delta:
        sha1, sha256, size = digests(delta)
        rows.append(dict(entry, Type="Delta", FileName=os.path.basename(delta),
                         SHA1=sha1, SHA256=sha256, Size=size))
    with open(path, "w") as f:
        json.dump({"Assets": rows + out}, f, separators=(",", ":"))
    for row in rows:
        print(f"  {row['Type']}\t{row['Version']}\t{row['FileName']}\t{row['Size']} bytes")


# ── the release to make the delta from ─────────────────


def parse_version(text):
    m = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+.*)?", text)
    if not m:
        return None
    core = tuple(int(x) for x in m.group(1, 2, 3))
    pre = m.group(4)
    if pre is None:
        return core, (1,)  # a release sorts after its pre-releases
    parts = tuple((0, int(p), "") if p.isdigit() else (1, 0, p) for p in pre.split("."))
    return core, (0,) + parts


def base(listing, tag):
    """The tag of the newest release older than `tag` with a signed Mac feed:
    any kind for a pre-release, a full release for a full release, as vpk's
    own download picks it for the other platforms."""
    with open(listing) as f:
        releases = json.load(f)
    mine = parse_version(tag)
    if mine is None:
        fail(f"{tag} is not a version")
    stable = len(mine[1]) == 1
    best = None
    for r in releases:
        names = {a["name"] for a in r.get("assets", [])}
        version = parse_version(r.get("tag_name", ""))
        if (r.get("draft") or version is None or version >= mine
                or (stable and r.get("prerelease"))
                or not {f"releases.{CHANNEL}.json", f"releases.{CHANNEL}.json.sig"} <= names):
            continue
        if best is None or version > best[0]:
            best = (version, r["tag_name"])
    if best:
        print(best[1])


# ── designated requirement ──────────────────────────────


def requirement(identifier, sha1, out):
    """`identifier "<id>" and certificate leaf = H"<sha1>"`, compiled the way
    Apple's csreq writes it (a requirement blob, Security's requirement.h):
    rcodesign reads only the compiled form, and writes none of its own for a
    certificate Apple did not issue."""
    digest = bytes.fromhex(sha1)
    if len(digest) != 20:
        fail("a certificate's SHA-1 is 20 bytes")

    def data(b):
        return struct.pack(">I", len(b)) + b + b"\0" * (-len(b) % 4)

    op_ident, op_anchor_hash, op_and = 2, 4, 6
    leaf = 0
    expr = (struct.pack(">I", op_and)
            + struct.pack(">I", op_ident) + data(identifier.encode())
            + struct.pack(">Ii", op_anchor_hash, leaf) + data(digest))
    body = struct.pack(">I", 1) + expr  # kind 1: an expression
    blob = struct.pack(">II", 0xFADE0C00, 8 + len(body)) + body
    with open(out, "wb") as f:
        f.write(blob)


COMMANDS = {
    "unpack": (unpack, 3),
    "pack": (pack, 3),
    "zip": (zip_app, 2),
    "feed": (feed, (3, 4)),
    "base": (base, 2),
    "requirement": (requirement, 3),
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        fail(__doc__)
    command, count = COMMANDS[sys.argv[1]]
    args = sys.argv[2:]
    if len(args) not in (count if isinstance(count, tuple) else (count,)):
        fail(__doc__)
    command(*args)
