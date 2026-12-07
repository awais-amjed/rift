// The Mac's chat video and sound player, in Objective-C, and the C calls Rust
// makes to it (rust/src/clips/macos/mod.rs). Built into the Rust library by
// rust/build.rs on the Mac only.
//
// AVFoundation plays a file Rust reads from memory a block at a time (the
// app's, rust/src/clips/source.rs): never a file on disk, since an attachment
// is decrypted message content. A clip's pictures come out as IOSurface
// BGRA pixel buffers for the runner's texture, its sound on the output asked
// for.
#ifndef RIFT_AV_CLIP_H_
#define RIFT_AV_CLIP_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The file a clip or a poster reads, from Rust.
typedef struct {
  // Rust's, handed back to |read|, and to |release| once nothing reads it.
  void *file;
  // Up to |length| bytes from |offset| into |out|: how many were read, fewer
  // only at the file's end; -1 when the clip is closing, -2 when the app could
  // not fetch them. May wait for the app; never called on the main thread.
  int64_t (*read)(void *file, uint64_t offset, uint8_t *out, uint64_t length);
  // Called once, from any thread.
  void (*release)(void *file);
  uint64_t length;
  // Its Uniform Type Identifier (rust/src/clips/content_type.rs), copied.
  const char *type;
} RiftAvFile;

typedef struct RiftAvClip RiftAvClip;

// What a clip's failure was.
enum {
  kRiftAvFine = 0,
  // Nothing on this Mac reads or decodes what the file holds.
  kRiftAvCannotDecode = 1,
  kRiftAvFailed = 2,
};

typedef struct {
  // 1 once it can play.
  int32_t ready;
  // 1 when it played to the end since last asked.
  int32_t ended;
  // kRiftAvFine, or why it cannot go on, with the player's words in |why|.
  int32_t failed;
  // 1 while a seek has not landed: AVFoundation still says the old place
  // then, so |position| is not to be believed.
  int32_t seeking;
  // Seconds; below 0 while not known.
  double position;
  double duration;
} RiftAvState;

// Opens |file| paused, its sound to play on the output whose Core Audio UID
// is |output| (NULL, empty or "default" for the system's). Takes |file|
// whatever happens. NULL, with why in |why|, when it would not open.
RiftAvClip *rift_av_clip_open(RiftAvFile file, const char *output, char *why,
                              size_t why_size);
void rift_av_clip_play(RiftAvClip *clip);
void rift_av_clip_pause(RiftAvClip *clip);
void rift_av_clip_seek(RiftAvClip *clip, uint64_t position_ms);
// 0 to 1.
void rift_av_clip_set_volume(RiftAvClip *clip, float volume);
// Where it is; the first time it is ready, this also asks for its first
// picture.
void rift_av_clip_state(RiftAvClip *clip, RiftAvState *state, char *why,
                        size_t why_size);
// The picture due now, a CVPixelBufferRef whose reference is the caller's;
// NULL when none is new.
void *rift_av_clip_picture(RiftAvClip *clip);
// Stops it and lets it go. Reads still running end with the file's close.
void rift_av_clip_close(RiftAvClip *clip);

// |file|'s first picture, turned as it plays, its longer side at most
// |longest|, as a JPEG in memory the caller frees with rift_av_free. Takes
// |file|. 0, or -1 with why in |why|.
int32_t rift_av_poster(RiftAvFile file, uint32_t longest, uint8_t **jpeg,
                       size_t *jpeg_size, char *why, size_t why_size);

// |bytes|' sound, at most |max_ms| of it, as 16-bit samples, one or two
// channels interleaved, in memory the caller frees with rift_av_free. 0, or
// -1 with why in |why|.
int32_t rift_av_decode_sound(const uint8_t *bytes, size_t size,
                             uint32_t max_ms, int16_t **samples,
                             size_t *frames, uint16_t *channels,
                             uint32_t *rate, char *why, size_t why_size);

void rift_av_free(void *memory);

#ifdef __cplusplus
}
#endif

#endif  // RIFT_AV_CLIP_H_
