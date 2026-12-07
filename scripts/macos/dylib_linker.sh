#!/bin/sh
# The Mac linker for the cross-build on Linux (build_rust.sh; a Mac uses its
# own): links the throwaway aarch64-apple-darwin dylibs a dependency asks for
# on the way (deep_filter's cdylib) with the rust-lld rustup ships, which
# rustc drives as ld64 (its linker flavor, set beside this). Rift's own
# library is a static one, which needs no linker; the app's link on the Mac
# is the real one. The SDK's .tbd stubs name targets this lld cannot read, so
# system libraries are left out and their symbols left to run time: nothing
# ever loads these dylibs.
LLD="$(rustc --print sysroot)/lib/rustlib/x86_64-unknown-linux-gnu/bin/rust-lld"
for arg; do
  shift
  case "$arg" in
    -l*) ;;
    *) set -- "$@" "$arg" ;;
  esac
done
exec "$LLD" "$@" -undefined dynamic_lookup
