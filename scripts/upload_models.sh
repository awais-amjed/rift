#!/usr/bin/env bash
# Prints the catalog entry for each downloaded model (lib/data/model_catalog.dart),
# and with --upload, adds the files the release does not have yet to the
# GitHub release `models` they are downloaded from.
#
#   scripts/upload_models.sh            # print the entries, change nothing
#   scripts/upload_models.sh --upload   # and upload what is missing (gh, signed in)
#
# The release only ever gains files: an older Rift keeps downloading the
# version it pinned. So a changed model goes up under a new published name
# (image_safety.v2.tflite), and a name already in the release is never
# replaced — gh refuses to, without --clobber, which this never passes.
#
# The release is a pre-release that is never "Latest", and has no update feed,
# so the updater passes over it (rust/src/updater/source.rs).
set -euo pipefail
cd "$(dirname "$0")/.."

repo=${REPO:-awais-amjed/rift}
tag=models

# ONNX Runtime, Microsoft's own CPU build, for DPDFNet where Ceva's runtime
# cannot run (rust/src/dpdfnet/onnx.rs); its licences ship in
# assets/licenses/onnxruntime.txt. Each archive is checked against the hash
# of Microsoft's release.
ort_version=1.28.2
ort_release=https://github.com/microsoft/onnxruntime/releases/download/v$ort_version
ort_linux=onnxruntime-linux-x64-$ort_version.tgz
ort_linux_sha256=d7209b8751b27b862b0c76332c2e20e203396edb5dab700ecf4bb485cf147415
ort_windows=onnxruntime-win-x64-$ort_version.zip
ort_windows_sha256=c4eedd29489d5feca21866d054638416f3655bf6b18851b3b6b85c8313e95c35
# The Mac's comes from Microsoft's NuGet package instead, at 1.28.0:
# github.com/microsoft/onnxruntime answered 404 when the Mac was ported (Dec 1
# 2026), and 1.28.2 is not on NuGet. The package is checked against its hash.
ort_mac_version=1.28.0
ort_nuget=https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$ort_mac_version/microsoft.ml.onnxruntime.$ort_mac_version.nupkg
ort_nuget_sha256=769d1d3ea8ab6cd69f737c9dd4d4462aa4ad0ccfa106eaf506efc40d7bead5db

# published name → file in this repository, ceva:<path> for a file in
# Ceva's DPDFNet download at the commit native/dpdfnet/build.sh pins,
# ort:<archive>:<path> for one in an ONNX Runtime archive, nuget:<path> for
# one in ONNX Runtime's NuGet package, or rnnoise: for RNNoise's weights,
# written from third_party/rnnoise
models=(
  "image_safety.v1.tflite=assets/models/image_safety.tflite"
  "rnnoise.v1.bin=rnnoise:"
  "dpdfnet8.ceva.v1.f32=ceva:models/dpdfnet8_48khz_hr/weights.f32"
  "dpdfnet2.ceva.v1.f32=ceva:models/dpdfnet2_48khz_hr/weights.f32"
  "dpdfnet8_48khz_hr.v1.onnx=rust/models/dpdfnet8_48khz_hr.onnx"
  "dpdfnet2_48khz_hr.v1.onnx=rust/models/dpdfnet2_48khz_hr.onnx"
  "libonnxruntime.linux-x64.$ort_version.so=ort:$ort_linux:lib/libonnxruntime.so.$ort_version"
  "onnxruntime.win-x64.$ort_version.dll=ort:$ort_windows:lib/onnxruntime.dll"
  "libonnxruntime.osx-arm64.$ort_mac_version.dylib=nuget:runtimes/osx-arm64/native/libonnxruntime.dylib"
)

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
# what goes up, apart from Ceva's download, which is unpacked beside it
upload=$stage/upload
mkdir "$upload"

# Ceva's download, fetched once and checked against build.sh's hash, as the
# build checks it; RIFT_DPDFNET_TARBALL names one already here.
ceva=
ceva_file() {
  if [[ -z $ceva ]]; then
    local commit sha256 tarball
    commit=$(sed -n 's/^commit=//p' native/dpdfnet/build.sh)
    sha256=$(sed -n 's/^sha256=//p' native/dpdfnet/build.sh)
    tarball=${RIFT_DPDFNET_TARBALL:-$stage/ceva.tar.gz}
    if [[ ! -f $tarball ]]; then
      curl -fsSL "https://github.com/ceva-ip/DPDFNet/archive/$commit.tar.gz" -o "$tarball"
    fi
    echo "$sha256  $tarball" | sha256sum -c --quiet
    ceva=$stage/ceva
    mkdir -p "$ceva"
    tar -C "$ceva" --strip-components=2 -xzf "$tarball" "DPDFNet-$commit/optimized_inference"
    (cd "$ceva" && sha256sum -c --quiet models/SHA256SUMS)
  fi
  echo "$ceva/$1"
}

# One file from an ONNX Runtime archive, which is fetched once and checked.
ort_file() {
  local archive=$1 member=$2 sha256 dir=$stage/ort
  case $archive in
    "$ort_linux") sha256=$ort_linux_sha256 ;;
    "$ort_windows") sha256=$ort_windows_sha256 ;;
  esac
  mkdir -p "$dir"
  if [[ ! -f $dir/$archive ]]; then
    curl -fsSL "$ort_release/$archive" -o "$dir/$archive"
    echo "$sha256  $dir/$archive" | sha256sum -c --quiet
  fi
  local out=$dir/${archive%.*}/$member
  if [[ ! -f $out ]]; then
    mkdir -p "$(dirname "$out")"
    # Both archives hold one top folder, named after the archive.
    case $archive in
      *.tgz) tar -xzOf "$dir/$archive" "${archive%.tgz}/$member" >"$out" ;;
      *.zip) unzip -p "$dir/$archive" "${archive%.zip}/$member" >"$out" ;;
    esac
  fi
  echo "$out"
}

# One file from ONNX Runtime's NuGet package, which is fetched once and
# checked.
nuget_file() {
  local member=$1 dir=$stage/nuget
  mkdir -p "$dir"
  if [[ ! -f $dir/ort.nupkg ]]; then
    curl -fsSL "$ort_nuget" -o "$dir/ort.nupkg"
    echo "$ort_nuget_sha256  $dir/ort.nupkg" | sha256sum -c --quiet
  fi
  local out=$dir/files/$member
  if [[ ! -f $out ]]; then
    mkdir -p "$(dirname "$out")"
    unzip -p "$dir/ort.nupkg" "$member" >"$out"
  fi
  echo "$out"
}

# RNNoise's weights as RNNoise's own write_weights.c writes them from
# rnnoise_data.c, the form rnnoise_model_from_buffer reads: the runner is built
# without them (native/noise_filter/CMakeLists.txt). The same every time.
rnnoise_file() {
  local dir=$stage/rnnoise src=third_party/rnnoise
  if [[ ! -f $dir/weights_blob.bin ]]; then
    mkdir -p "$dir"
    cc -O2 -w -DDISABLE_DEBUG_FLOAT -DDUMP_BINARY_WEIGHTS \
      -I"$src/include" -I"$src/src" "$src/src/write_weights.c" \
      -o "$dir/write_weights" -lm
    (cd "$dir" && ./write_weights)
  fi
  echo "$dir/weights_blob.bin"
}

# Uploading, a file the release already has is not fetched again: its source
# may be gone (github.com/microsoft/onnxruntime answered 404 for the whole
# repository on Dec 5 2026), and it could not be replaced anyway. Printing
# fetches everything, so the Linux and Windows ONNX Runtime entries need that
# repository back, or another copy of Microsoft's archives.
have=
if [[ ${1:-} == --upload ]]; then
  have=$(gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' 2>/dev/null) || have=
fi

for entry in "${models[@]}"; do
  published=${entry%%=*}
  source=${entry#*=}
  if grep -qxF "$published" <<<"$have"; then
    echo "already there: $published"
    continue
  fi
  if [[ $source == ceva:* ]]; then
    ceva_file "${source#ceva:}" >/dev/null
    source=$ceva/${source#ceva:}
  elif [[ $source == rnnoise: ]]; then
    source=$(rnnoise_file)
  elif [[ $source == ort:* ]]; then
    source=${source#ort:}
    source=$(ort_file "${source%%:*}" "${source#*:}")
  elif [[ $source == nuget:* ]]; then
    source=$(nuget_file "${source#nuget:}")
  fi
  [[ -f $source ]] || { echo "missing: $source" >&2; exit 1; }
  size=$(stat -c %s "$source")
  hash=$(sha256sum "$source" | cut -d' ' -f1)
  printf "%s\n  published: '%s',\n  size: %s,\n  sha256: '%s',\n\n" \
    "$source" "$published" "$size" "$hash"
  cp "$source" "$upload/$published"
done

[[ ${1:-} == --upload ]] || exit 0

# The GitHub mirror is pushed from Forgejo (origin) and drops a tag origin
# lacks; GitHub then turns the release back into a draft, which the app
# cannot download from. So the tag has to be on origin, and the release public.
if ! git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null; then
  echo "the tag $tag is not on origin: the next mirror push would delete it on GitHub." >&2
  echo "push it first: git tag $tag origin/dev && git push origin refs/tags/$tag" >&2
  exit 1
fi
if ! gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  gh release create "$tag" --repo "$repo" --prerelease --latest=false \
    --title "Models" \
    --notes "Files Rift downloads instead of shipping. Each is pinned by its SHA-256 in the app (lib/data/model_catalog.dart); files are only ever added here, never replaced."
fi

if [[ $(gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft) == true ]]; then
  echo "the release $tag is a draft, so nothing in it can be downloaded." >&2
  echo "publish it: gh release edit $tag --repo $repo --draft=false --prerelease --latest=false" >&2
  exit 1
fi

have=$(gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name')
for file in "$upload"/*; do
  [[ -e $file ]] || continue # nothing new to send
  name=$(basename "$file")
  if grep -qxF "$name" <<<"$have"; then
    echo "already there: $name"
  else
    gh release upload "$tag" "$file" --repo "$repo"
    echo "uploaded: $name"
  fi
done
