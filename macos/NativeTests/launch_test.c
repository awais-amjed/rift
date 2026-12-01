// Tests for macos/Runner/Native/RiftLaunch.c, which has no Mac API in it, so
// they run on Linux as well:
//
//   cc -Wall -I macos/Runner/Native macos/NativeTests/launch_test.c
//      macos/Runner/Native/RiftLaunch.c -o launch_test && ./launch_test
//
// Not part of the app: Xcode builds macos/Runner only.
#include <stdio.h>
#include <string.h>

#include "RiftLaunch.h"

static int failures = 0;

#define CHECK(cond)                                              \
  do {                                                           \
    if (!(cond)) {                                               \
      fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #cond); \
      failures++;                                                \
    }                                                            \
  } while (0)

static int same(const char *a, const char *b) {
  return a != NULL && b != NULL && strcmp(a, b) == 0;
}

static void profile(void) {
  const char *none[] = {"RiftChat"};
  CHECK(same(rift_launch_profile(1, none, NULL, 0), ""));
  CHECK(same(rift_launch_profile(1, none, NULL, 1), "dev"));
  CHECK(same(rift_launch_profile(1, none, "", 1), "dev"));

  const char *two[] = {"RiftChat", "--rift-profile=lana", "--minimized",
                       "--rift-profile=cara"};
  // The last one, as Dart reads them.
  CHECK(same(rift_launch_profile(4, two, NULL, 0), "cara"));
  // The environment first.
  CHECK(same(rift_launch_profile(4, two, "dave", 0), "dave"));

  // An empty value names nothing.
  const char *empty[] = {"RiftChat", "--rift-profile="};
  CHECK(same(rift_launch_profile(2, empty, NULL, 0), ""));
}

static void minimized(void) {
  const char *hidden[] = {"RiftChat", "--rift-profile=x", "--minimized"};
  CHECK(rift_launch_minimized(3, hidden));
  const char *shown[] = {"RiftChat", "--minimizedx"};
  CHECK(!rift_launch_minimized(2, shown));
}

static void link(void) {
  const char *scheme[] = {"RiftChat", "--rift-profile=x",
                          "rift://join#https://a.example#c0de"};
  CHECK(same(rift_launch_link(3, scheme),
             "rift://join#https://a.example#c0de"));
  const char *upper[] = {"RiftChat", "RIFT://join#https://a#1"};
  CHECK(same(rift_launch_link(2, upper), "RIFT://join#https://a#1"));
  const char *web[] = {"RiftChat", "https://joinrift.app/join#https://a#1"};
  CHECK(same(rift_launch_link(2, web), "https://joinrift.app/join#https://a#1"));
  // Another site's page, and an argument that only mentions the scheme.
  const char *other[] = {"RiftChat", "https://example.com/join#x#1",
                         "--rift-profile=rift:x", "-NSDocumentRevisionsDebugMode"};
  CHECK(rift_launch_link(4, other) == NULL);
}

static void socket_path(void) {
  char out[104];
  CHECK(rift_launch_socket_path(out, sizeof out, "/var/folders/ab/T",
                                "com.codingfries.rift", "") == 0);
  CHECK(same(out, "/var/folders/ab/T/com.codingfries.rift..sock"));
  CHECK(rift_launch_socket_path(out, sizeof out, "/var/folders/ab/T/",
                                "com.codingfries.rift.dev", "a/b") == 0);
  CHECK(same(out, "/var/folders/ab/T/com.codingfries.rift.dev.a_b.sock"));

  // Too long for a socket: a hash of the name, the same each time.
  char again[104];
  const char *dir = "/var/folders/zz/abcdefghijklmnopqrstuvwxyz012345/T";
  const char *long_profile = "a-profile-name-that-is-really-rather-long-indeed";
  CHECK(rift_launch_socket_path(out, sizeof out, dir, "com.codingfries.rift",
                                long_profile) == 0);
  CHECK(rift_launch_socket_path(again, sizeof again, dir,
                                "com.codingfries.rift", long_profile) == 0);
  CHECK(same(out, again));
  CHECK(strstr(out, "012345/T/rift.") != NULL);
  CHECK(strcmp(out + strlen(out) - 5, ".sock") == 0);
  CHECK(strlen(out) < sizeof out);
  // Another profile, another name.
  CHECK(rift_launch_socket_path(again, sizeof again, dir,
                                "com.codingfries.rift",
                                "a-profile-name-that-is-really-rather-long-indeee") == 0);
  CHECK(!same(out, again));

  // No room even for that.
  char tiny[16];
  CHECK(rift_launch_socket_path(tiny, sizeof tiny, dir, "com.codingfries.rift",
                                "") == -1);
}

static void request(void) {
  char out[64];
  size_t n = rift_launch_request(out, sizeof out, 0, NULL);
  CHECK(n == 1 && out[0] == RIFT_LAUNCH_SHOW);
  n = rift_launch_request(out, sizeof out, 1, "rift://join#a#1");
  CHECK(n == 16 && out[0] == RIFT_LAUNCH_STAY_HIDDEN);
  CHECK(memcmp(out + 1, "rift://join#a#1", 15) == 0);
  // Cut to the room there is.
  n = rift_launch_request(out, 4, 0, "rift://join#a#1");
  CHECK(n == 4 && memcmp(out, "srif", 4) == 0);
}

int main(void) {
  profile();
  minimized();
  link();
  socket_path();
  request();
  if (failures == 0) printf("ok\n");
  return failures == 0 ? 0 : 1;
}
