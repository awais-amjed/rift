// What a start of Rift asked for, read from its command line: plain C with no
// Mac API, so it is tested on any computer (macos/NativeTests). The single
// copy per profile (RiftSingleInstance.m) and the start out of sight
// (RiftLoginItem.m) act on it.
#ifndef RIFT_LAUNCH_H_
#define RIFT_LAUNCH_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// What a later start asks of the running copy, its request's first byte:
// show the window, or leave it as it is (a start at sign-in with --minimized
// firing after Rift was opened by hand).
#define RIFT_LAUNCH_SHOW 's'
#define RIFT_LAUNCH_STAY_HIDDEN 'm'

// What the running copy answers: done, or on its way out, so the start is to
// wait for it to go and then run as the first.
#define RIFT_LAUNCH_DONE 'k'
#define RIFT_LAUNCH_QUITTING 'q'

// The longest request read: the first byte and a link.
#define RIFT_LAUNCH_REQUEST_MAX 4096

// The profile Dart resolves (StorageNamespace): |env| (RIFT_PROFILE) when set
// and not empty, else the last `--rift-profile=<name>`, else "dev" for a
// debug build and "" for release. Points into |env| or |argv|.
const char *rift_launch_profile(int argc, const char *const *argv,
                                const char *env, int debug_build);

// Whether `--minimized` is among the arguments.
int rift_launch_minimized(int argc, const char *const *argv);

// The first argument that is an invite link Rift opens: `rift:…`, or the
// clickable `https://joinrift.app/join…` (InviteLink in Dart). NULL if none.
const char *rift_launch_link(int argc, const char *const *argv);

// `<dir>/<bundle_id>.<profile>.sock` into |out|, a slash in the profile made
// `_`. A Unix socket's path has a short limit (104 bytes on macOS, counted by
// |limit| with its NUL), so a name that does not fit is shortened to
// `<dir>/rift.<hash>.sock`, the hash of the full name. 0 when written, -1 when
// even that does not fit.
int rift_launch_socket_path(char *out, size_t limit, const char *dir,
                            const char *bundle_id, const char *profile);

// The request a later start sends: one of the asks above, then |link| (may be
// NULL). Returns its length, cut to |size|.
size_t rift_launch_request(char *out, size_t size, int minimized,
                           const char *link);

#ifdef __cplusplus
}
#endif

#endif  // RIFT_LAUNCH_H_
