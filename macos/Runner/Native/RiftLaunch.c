#include "RiftLaunch.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

static const char kProfileFlag[] = "--rift-profile=";
static const char kMinimizedFlag[] = "--minimized";
static const char kWebLink[] = "https://joinrift.app/join";

const char *rift_launch_profile(int argc, const char *const *argv,
                                const char *env, int debug_build) {
  if (env != NULL && *env != '\0') return env;
  const size_t flag = sizeof kProfileFlag - 1;
  const char *profile = NULL;
  for (int i = 1; i < argc; i++) {
    if (strncmp(argv[i], kProfileFlag, flag) == 0 && argv[i][flag] != '\0') {
      profile = argv[i] + flag;
    }
  }
  if (profile != NULL) return profile;
  return debug_build ? "dev" : "";
}

int rift_launch_minimized(int argc, const char *const *argv) {
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], kMinimizedFlag) == 0) return 1;
  }
  return 0;
}

const char *rift_launch_link(int argc, const char *const *argv) {
  for (int i = 1; i < argc; i++) {
    if (strncasecmp(argv[i], "rift:", 5) == 0 ||
        strncmp(argv[i], kWebLink, sizeof kWebLink - 1) == 0) {
      return argv[i];
    }
  }
  return NULL;
}

// FNV-1a, 64 bits: enough to keep two profiles' sockets apart.
static uint64_t hash_name(const char *bundle_id, const char *profile) {
  uint64_t hash = 0xcbf29ce484222325ULL;
  const char *parts[] = {bundle_id, ".", profile};
  for (size_t p = 0; p < 3; p++) {
    for (const unsigned char *c = (const unsigned char *)parts[p]; *c; c++) {
      hash = (hash ^ *c) * 0x100000001b3ULL;
    }
  }
  return hash;
}

int rift_launch_socket_path(char *out, size_t limit, const char *dir,
                            const char *bundle_id, const char *profile) {
  size_t dir_length = strlen(dir);
  while (dir_length > 1 && dir[dir_length - 1] == '/') dir_length--;
  int n = snprintf(out, limit, "%.*s/%s.%s.sock", (int)dir_length, dir,
                   bundle_id, profile);
  if (n >= 0 && (size_t)n < limit) {
    // The profile's own slashes would be folders.
    for (char *c = out + dir_length + 1 + strlen(bundle_id) + 1; *c; c++) {
      if (*c == '/') *c = '_';
    }
    return 0;
  }
  n = snprintf(out, limit, "%.*s/rift.%016llx.sock", (int)dir_length, dir,
               (unsigned long long)hash_name(bundle_id, profile));
  if (n >= 0 && (size_t)n < limit) return 0;
  if (limit > 0) out[0] = '\0';
  return -1;
}

size_t rift_launch_request(char *out, size_t size, int minimized,
                           const char *link) {
  if (size == 0) return 0;
  out[0] = minimized ? RIFT_LAUNCH_STAY_HIDDEN : RIFT_LAUNCH_SHOW;
  size_t length = 1;
  if (link != NULL) {
    size_t n = strlen(link);
    if (n > size - length) n = size - length;
    memcpy(out + length, link, n);
    length += n;
  }
  return length;
}
