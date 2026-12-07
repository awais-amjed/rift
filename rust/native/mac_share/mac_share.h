// A Mac share on Rift's own encoder: VideoToolbox's (vt_encoder.c), fed from a
// ScreenCaptureKit stream of what Apple's picker chose (sck_capture.m). Built
// into the Rust library by rust/build.rs for the Mac only, and driven from
// rust/src/screenshare/encoder/videotoolbox.rs and capture_sck.rs; the logic
// stays in Rust, this is only what the system's own headers have to check.
#ifndef RIFT_MAC_SHARE_H
#define RIFT_MAC_SHARE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ── Log ───────────────────────────────────────────────────────

/// A line for the app's log: never a secret, never a picture's content.
typedef void (*RiftMacLog)(int32_t warning, const char *line);
void rift_mac_share_set_log(RiftMacLog log);

// ── VideoToolbox ──────────────────────────────────────────────

/// What a share's H264 is made in, or H265's Main.
enum {
  RIFT_VT_H264_BASELINE = 0,
  RIFT_VT_H264_HIGH = 1,
  RIFT_VT_HEVC_MAIN = 2,
};

/// What the session is opened for (`vt_stream::VtConfig` in Rust).
typedef struct RiftVtConfig {
  int32_t profile;
  int32_t width;
  int32_t height;
  int32_t fps;
  /// A keyframe at least this often, in pictures and in seconds.
  int32_t key_interval;
  double key_interval_seconds;
  int64_t average_bps;
  /// At most this many bytes in any stretch of this many seconds.
  int64_t limit_bytes;
  double limit_seconds;
  /// VideoToolbox's low-latency rate control, which opens again without it if
  /// refused.
  int32_t low_latency;
} RiftVtConfig;

/// The most parameter sets handed over with a keyframe: H265's VPS, SPS, PPS,
/// and room for a second PPS.
#define RIFT_VT_MOST_SETS 4

/// One encoded picture, valid for the length of the output call: NAL units
/// each behind a big-endian length of `length_size` bytes (AVCC / HVCC), and
/// with a keyframe the format's parameter sets, bare.
typedef struct RiftVtPacket {
  const uint8_t *data;
  size_t len;
  int32_t length_size;
  const uint8_t *sets[RIFT_VT_MOST_SETS];
  size_t set_lens[RIFT_VT_MOST_SETS];
  size_t set_count;
  int64_t timestamp_us;
  int32_t keyframe;
} RiftVtPacket;

/// Called on VideoToolbox's own thread for every picture: `status` is
/// VideoToolbox's (0, or why it failed), `packet` null for a picture it
/// dropped or failed, and `keyframe_asked` whether the picture was sent to be
/// a keyframe.
typedef void (*RiftVtOutput)(void *ctx, int32_t status, const RiftVtPacket *packet,
                             int32_t keyframe_asked);

typedef struct RiftVtEncoder RiftVtEncoder;

/// Opens a session on the Mac's hardware encoder, or null with why in `error`.
RiftVtEncoder *rift_vt_open(const RiftVtConfig *config, RiftVtOutput output, void *ctx,
                            char *error, size_t error_len);
/// Whether the low-latency rate control it was asked for was taken.
int32_t rift_vt_low_latency(const RiftVtEncoder *encoder);
/// Whether each picture comes out before the next goes in.
int32_t rift_vt_holds_nothing(const RiftVtEncoder *encoder);
/// Moves the average rate and the cap; VideoToolbox's status.
int32_t rift_vt_set_rate(RiftVtEncoder *encoder, int64_t average_bps, int64_t limit_bytes,
                         double limit_seconds);
/// A picture from memory: `width * height` bytes of Y, then the interleaved
/// U and V at half size, tightly packed, at the session's size.
int32_t rift_vt_send_nv12(RiftVtEncoder *encoder, const uint8_t *nv12, int64_t timestamp_us,
                          int32_t keyframe);
/// A picture still on the GPU, a `CVPixelBufferRef` of any size and of a
/// format VideoToolbox's pixel transfer reads: scaled to fit and put between
/// black bars on the GPU where its size or format is not the session's.
int32_t rift_vt_send_surface(RiftVtEncoder *encoder, void *pixel_buffer, int64_t timestamp_us,
                             int32_t keyframe);
/// The last picture sent on the GPU again; RIFT_VT_NOTHING_KEPT after one from
/// memory, or none.
#define RIFT_VT_NOTHING_KEPT 1
int32_t rift_vt_repeat(RiftVtEncoder *encoder, int64_t timestamp_us, int32_t keyframe);
/// Encodes what is waiting, stops the session and frees it: no output call
/// comes after this returns.
void rift_vt_close(RiftVtEncoder *encoder);

// ── ScreenCaptureKit ──────────────────────────────────────────

/// What Apple's picker chose: an `SCContentFilter`, held.
typedef struct RiftSckPicked RiftSckPicked;

/// The picker's answer, on a queue of the system's: `picked` (yours to free
/// with rift_sck_picked_free) or, with none, null for a picker closed without a
/// choice and `error` for one that failed.
typedef void (*RiftSckPickDone)(void *ctx, RiftSckPicked *picked, const char *error);

/// Puts Apple's picker up, for screens or for windows; the answer comes once.
/// Non-zero when it could not be put up (before macOS 14).
int32_t rift_sck_pick(int32_t windows, RiftSckPickDone done, void *ctx);
/// Takes the picker down without an answer, if it is still up (not yet driven
/// on a Mac: a share stopped while Rift's picker is up).
void rift_sck_pick_end(void);
/// The chosen content's size in pixels.
void rift_sck_picked_size(const RiftSckPicked *picked, uint32_t *width, uint32_t *height);
void rift_sck_picked_free(RiftSckPicked *picked);

/// A picture from the stream: a `CVPixelBufferRef` in BGRA on an IOSurface,
/// borrowed for the call (retain it to keep it). Only pictures that changed
/// come, on one queue, in order.
typedef void (*RiftSckFrame)(void *ctx, void *pixel_buffer);
/// The stream stopped by itself, and why: the window closed, the display went.
typedef void (*RiftSckStopped)(void *ctx, const char *error);

typedef struct RiftSckStream RiftSckStream;

/// Starts capturing the picked content at its own size, at most `max_fps`
/// pictures a second, the cursor drawn or not. Null with why in `error`.
RiftSckStream *rift_sck_start(const RiftSckPicked *picked, int32_t max_fps, int32_t cursor,
                              RiftSckFrame frame, RiftSckStopped stopped, void *ctx,
                              char *error, size_t error_len);
/// A new most pictures a second.
void rift_sck_set_fps(RiftSckStream *stream, int32_t max_fps);
/// Stops the stream and waits for it: no call comes after this returns.
void rift_sck_stop(RiftSckStream *stream);

// ── Pictures ──────────────────────────────────────────────────

/// `CFRetain` / `CFRelease` for a picture kept past its call.
void *rift_cv_retain(void *pixel_buffer);
void rift_cv_release(void *pixel_buffer);
void rift_cv_size(void *pixel_buffer, uint32_t *width, uint32_t *height);
/// Locks a BGRA picture for reading from memory; null if it cannot be. Unlock
/// once read.
const uint8_t *rift_cv_lock(void *pixel_buffer, uint32_t *stride);
void rift_cv_unlock(void *pixel_buffer);

#ifdef __cplusplus
}
#endif

#endif
