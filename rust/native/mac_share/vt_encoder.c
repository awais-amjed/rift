// A share's H264 or H265 on the Mac's hardware encoder, through VideoToolbox:
// the third backend beside FFmpeg's on Linux and Windows
// (rust/src/screenshare/encoder/videotoolbox.rs drives it). Real time, no
// reordering, the rate moved on every request WebRTC makes, a keyframe when
// asked. Pictures come from memory (copied into the session's own buffers) or
// as IOSurfaces from ScreenCaptureKit, scaled and converted on the GPU by
// VideoToolbox's pixel transfer; neither comes back to the CPU.
//
// Pictures are BT.601 in limited range, as on every other platform
// (`ffenc.c`): libyuv converts memory pictures that way, and the pixel
// transfer is told to as well, so a viewer decodes the same colours from both.
#include "mac_share.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>
#include <stdarg.h>
#include <stdio.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

static RiftMacLog rift_log;

void rift_mac_share_set_log(RiftMacLog log) { rift_log = log; }

// Shared with sck_capture.m.
void rift_mac_share_log(int32_t warning, const char *format, ...) {
  if (!rift_log) return;
  char line[512];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof line, format, args);
  va_end(args);
  rift_log(warning, line);
}

struct RiftVtEncoder {
  VTCompressionSessionRef session;
  VTPixelTransferSessionRef transfer;
  /// The last picture sent on the GPU, as the session's own buffer, for a
  /// still screen's repeats: ScreenCaptureKit's is given back at once.
  CVPixelBufferRef last;
  RiftVtOutput output;
  void *ctx;
  int32_t width;
  int32_t height;
  CMVideoCodecType codec;
  int32_t low_latency;
  /// Whether each picture comes out before the next goes in: told to hold
  /// none, or on the low-latency rate control, which holds none either.
  int32_t holds_nothing;
  /// Whether the pixel transfer letterboxes (a shape other than the
  /// session's) or fills (one near enough to it).
  int32_t letterboxing;
};

// ── Values ────────────────────────────────────────────────────

static CFNumberRef number_i32(int32_t value) {
  return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &value);
}

static CFNumberRef number_i64(int64_t value) {
  return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &value);
}

static CFNumberRef number_f64(double value) {
  return CFNumberCreate(kCFAllocatorDefault, kCFNumberFloat64Type, &value);
}

static CFDictionaryRef dictionary(const void **keys, const void **values, CFIndex count) {
  return CFDictionaryCreate(kCFAllocatorDefault, keys, values, count,
                            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

/// Sets a property, releasing `value`; says VideoToolbox's answer, and logs a
/// refusal by `name`.
static OSStatus set_owned(VTSessionRef session, CFStringRef key, CFTypeRef value,
                          const char *name) {
  OSStatus status = VTSessionSetProperty(session, key, value);
  if (value) CFRelease(value);
  if (status != noErr) rift_mac_share_log(1, "VideoToolbox refused %s (%d)", name, (int)status);
  return status;
}

static OSStatus set_bool(VTSessionRef session, CFStringRef key, Boolean value, const char *name) {
  OSStatus status = VTSessionSetProperty(session, key, value ? kCFBooleanTrue : kCFBooleanFalse);
  if (status != noErr) rift_mac_share_log(1, "VideoToolbox refused %s (%d)", name, (int)status);
  return status;
}

static CFArrayRef rate_limits(int64_t bytes, double seconds) {
  CFNumberRef pair[2] = {number_i64(bytes), number_f64(seconds)};
  CFArrayRef limits = CFArrayCreate(kCFAllocatorDefault, (const void **)pair, 2,
                                    &kCFTypeArrayCallBacks);
  CFRelease(pair[0]);
  CFRelease(pair[1]);
  return limits;
}

// ── Output ────────────────────────────────────────────────────

static OSStatus parameter_set(CMVideoCodecType codec, CMFormatDescriptionRef format, size_t index,
                              const uint8_t **set, size_t *size, size_t *count,
                              int *length_size) {
  if (codec == kCMVideoCodecType_HEVC) {
    return CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, index, set, size, count,
                                                              length_size);
  }
  return CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, index, set, size, count,
                                                            length_size);
}

static void on_output(void *refcon, void *frame_refcon, OSStatus status,
                      VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
  RiftVtEncoder *encoder = refcon;
  // `encode` marks a picture asked to be a keyframe.
  int32_t keyframe_asked = frame_refcon != NULL;
  if (status != noErr) {
    encoder->output(encoder->ctx, status, NULL, keyframe_asked);
    return;
  }
  if (!sample || (flags & kVTEncodeInfo_FrameDropped) || !CMSampleBufferDataIsReady(sample)) {
    encoder->output(encoder->ctx, noErr, NULL, keyframe_asked);
    return;
  }
  RiftVtPacket packet;
  memset(&packet, 0, sizeof packet);

  packet.keyframe = 1;
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
  if (attachments && CFArrayGetCount(attachments) > 0) {
    CFDictionaryRef first = CFArrayGetValueAtIndex(attachments, 0);
    const void *not_sync = NULL;
    if (CFDictionaryGetValueIfPresent(first, kCMSampleAttachmentKey_NotSync, &not_sync) &&
        not_sync && CFBooleanGetValue((CFBooleanRef)not_sync)) {
      packet.keyframe = 0;
    }
  }

  CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
  packet.timestamp_us =
      CMTIME_IS_NUMERIC(pts) ? CMTimeConvertScale(pts, 1000000, kCMTimeRoundingMethod_Default).value
                             : 0;

  packet.length_size = 4;
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
  if (format) {
    size_t count = 0;
    int length_size = 0;
    if (parameter_set(encoder->codec, format, 0, NULL, NULL, &count, &length_size) == noErr) {
      if (length_size > 0) packet.length_size = length_size;
      for (size_t i = 0; packet.keyframe && i < count && i < RIFT_VT_MOST_SETS; i++) {
        const uint8_t *set = NULL;
        size_t size = 0;
        if (parameter_set(encoder->codec, format, i, &set, &size, NULL, NULL) == noErr && set) {
          packet.sets[packet.set_count] = set;
          packet.set_lens[packet.set_count] = size;
          packet.set_count++;
        }
      }
    }
  }

  CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
  if (!block) {
    encoder->output(encoder->ctx, noErr, NULL, keyframe_asked);
    return;
  }
  size_t len = CMBlockBufferGetDataLength(block);
  char *data = NULL;
  size_t at_offset = 0;
  size_t total = 0;
  uint8_t *copy = NULL;
  if (CMBlockBufferGetDataPointer(block, 0, &at_offset, &total, &data) != kCMBlockBufferNoErr ||
      at_offset < len) {
    copy = malloc(len ? len : 1);
    if (!copy || CMBlockBufferCopyDataBytes(block, 0, len, copy) != kCMBlockBufferNoErr) {
      free(copy);
      encoder->output(encoder->ctx, kVTVideoEncoderMalfunctionErr, NULL, keyframe_asked);
      return;
    }
    data = (char *)copy;
  }
  packet.data = (const uint8_t *)data;
  packet.len = len;
  encoder->output(encoder->ctx, noErr, &packet, keyframe_asked);
  free(copy);
}

// ── Opening ───────────────────────────────────────────────────

static CFStringRef profile_level(int32_t profile, int first_choice) {
  switch (profile) {
    case RIFT_VT_H264_HIGH:
      // Constrained High is what the low-latency rate control takes; plain
      // High where that is refused. Neither has B-frames here.
      return first_choice ? kVTProfileLevel_H264_ConstrainedHigh_AutoLevel
                          : kVTProfileLevel_H264_High_AutoLevel;
    case RIFT_VT_H264_BASELINE:
      return first_choice ? kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel
                          : kVTProfileLevel_H264_Baseline_AutoLevel;
    default:
      return kVTProfileLevel_HEVC_Main_AutoLevel;
  }
}

static OSStatus create_session(RiftVtEncoder *encoder, const RiftVtConfig *config,
                               int low_latency) {
  const void *spec_keys[2] = {kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder,
                              kVTVideoEncoderSpecification_EnableLowLatencyRateControl};
  const void *spec_values[2] = {kCFBooleanTrue, kCFBooleanTrue};
  CFDictionaryRef spec = dictionary(spec_keys, spec_values, low_latency ? 2 : 1);

  CFNumberRef format = number_i32(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
  CFNumberRef width = number_i32(config->width);
  CFNumberRef height = number_i32(config->height);
  CFDictionaryRef surface = dictionary(NULL, NULL, 0);
  const void *source_keys[4] = {kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferWidthKey,
                                kCVPixelBufferHeightKey, kCVPixelBufferIOSurfacePropertiesKey};
  const void *source_values[4] = {format, width, height, surface};
  CFDictionaryRef source = dictionary(source_keys, source_values, 4);

  OSStatus status = VTCompressionSessionCreate(
      kCFAllocatorDefault, config->width, config->height, encoder->codec, spec, source,
      kCFAllocatorDefault, on_output, encoder, &encoder->session);
  CFRelease(spec);
  CFRelease(source);
  CFRelease(surface);
  CFRelease(format);
  CFRelease(width);
  CFRelease(height);
  return status;
}

RiftVtEncoder *rift_vt_open(const RiftVtConfig *config, RiftVtOutput output, void *ctx,
                            char *error, size_t error_len) {
  RiftVtEncoder *encoder = calloc(1, sizeof *encoder);
  if (!encoder) {
    snprintf(error, error_len, "no memory for an encoder");
    return NULL;
  }
  encoder->output = output;
  encoder->ctx = ctx;
  encoder->width = config->width;
  encoder->height = config->height;
  encoder->codec =
      config->profile == RIFT_VT_HEVC_MAIN ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264;

  encoder->low_latency = config->low_latency;
  OSStatus status = create_session(encoder, config, encoder->low_latency);
  if (status != noErr && encoder->low_latency) {
    rift_mac_share_log(0, "VideoToolbox has no low-latency rate control here (%d)", (int)status);
    encoder->low_latency = 0;
    status = create_session(encoder, config, 0);
  }
  if (status != noErr) {
    snprintf(error, error_len, "VideoToolbox would not open a hardware %s encoder at %dx%d (%d)",
             encoder->codec == kCMVideoCodecType_HEVC ? "H265" : "H264", (int)config->width,
             (int)config->height, (int)status);
    free(encoder);
    return NULL;
  }
  VTSessionRef session = encoder->session;

  // What a share cannot do without: real time, no picture reordered (WebRTC
  // sends them in the order they come), the profile the track says.
  OSStatus needed = set_bool(session, kVTCompressionPropertyKey_RealTime, true, "real time");
  if (needed == noErr) {
    needed = set_bool(session, kVTCompressionPropertyKey_AllowFrameReordering, false,
                      "no reordering");
  }
  if (needed == noErr) {
    needed = VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel,
                                  profile_level(config->profile, 1));
    if (needed != noErr && config->profile != RIFT_VT_HEVC_MAIN) {
      needed = VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel,
                                    profile_level(config->profile, 0));
    }
    if (needed != noErr) rift_mac_share_log(1, "VideoToolbox refused the profile (%d)", (int)needed);
  }
  if (needed == noErr) {
    needed = set_owned(session, kVTCompressionPropertyKey_AverageBitRate,
                       number_i64(config->average_bps), "the average rate");
  }
  if (needed != noErr) {
    snprintf(error, error_len, "VideoToolbox's encoder would not take a share's settings (%d)",
             (int)needed);
    VTCompressionSessionInvalidate(encoder->session);
    CFRelease(encoder->session);
    free(encoder);
    return NULL;
  }

  // What is better with than without, and logged when refused.
  set_owned(session, kVTCompressionPropertyKey_DataRateLimits,
            rate_limits(config->limit_bytes, config->limit_seconds), "the rate cap");
  set_owned(session, kVTCompressionPropertyKey_ExpectedFrameRate, number_i32(config->fps),
            "the frame rate");
  set_owned(session, kVTCompressionPropertyKey_MaxKeyFrameInterval,
            number_i32(config->key_interval), "the keyframe interval");
  set_owned(session, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
            number_f64(config->key_interval_seconds), "the keyframe interval's length");
  OSStatus delay = set_owned(session, kVTCompressionPropertyKey_MaxFrameDelayCount,
                             number_i32(0), "no picture held back");
  encoder->holds_nothing = delay == noErr || encoder->low_latency;
  set_bool(session, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, true,
           "speed over quality");
  VTSessionSetProperty(session, kVTCompressionPropertyKey_ColorPrimaries,
                       kCVImageBufferColorPrimaries_ITU_R_709_2);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_TransferFunction,
                       kCVImageBufferTransferFunction_ITU_R_709_2);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_YCbCrMatrix,
                       kCVImageBufferYCbCrMatrix_ITU_R_601_4);
  VTCompressionSessionPrepareToEncodeFrames(encoder->session);

  if (VTPixelTransferSessionCreate(kCFAllocatorDefault, &encoder->transfer) == noErr) {
    VTSessionSetProperty(encoder->transfer, kVTPixelTransferPropertyKey_ScalingMode,
                         kVTScalingMode_Letterbox);
    encoder->letterboxing = 1;
    VTSessionSetProperty(encoder->transfer, kVTPixelTransferPropertyKey_DestinationColorPrimaries,
                         kCVImageBufferColorPrimaries_ITU_R_709_2);
    VTSessionSetProperty(encoder->transfer,
                         kVTPixelTransferPropertyKey_DestinationTransferFunction,
                         kCVImageBufferTransferFunction_ITU_R_709_2);
    VTSessionSetProperty(encoder->transfer, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
                         kCVImageBufferYCbCrMatrix_ITU_R_601_4);
  } else {
    encoder->transfer = NULL;
    rift_mac_share_log(1, "VideoToolbox has no pixel transfer: only pictures from memory");
  }
  return encoder;
}

int32_t rift_vt_low_latency(const RiftVtEncoder *encoder) { return encoder->low_latency; }

int32_t rift_vt_holds_nothing(const RiftVtEncoder *encoder) { return encoder->holds_nothing; }

int32_t rift_vt_set_rate(RiftVtEncoder *encoder, int64_t average_bps, int64_t limit_bytes,
                         double limit_seconds) {
  CFNumberRef average = number_i64(average_bps);
  OSStatus status =
      VTSessionSetProperty(encoder->session, kVTCompressionPropertyKey_AverageBitRate, average);
  CFRelease(average);
  if (status != noErr) return status;
  CFArrayRef limits = rate_limits(limit_bytes, limit_seconds);
  // A cap refused is not the rate refused: the average moved.
  VTSessionSetProperty(encoder->session, kVTCompressionPropertyKey_DataRateLimits, limits);
  CFRelease(limits);
  return noErr;
}

// ── Pictures ──────────────────────────────────────────────────

static OSStatus encode(RiftVtEncoder *encoder, CVPixelBufferRef picture, int64_t timestamp_us,
                       int32_t keyframe) {
  CFDictionaryRef options = NULL;
  if (keyframe) {
    const void *keys[1] = {kVTEncodeFrameOptionKey_ForceKeyFrame};
    const void *values[1] = {kCFBooleanTrue};
    options = dictionary(keys, values, 1);
  }
  // Marked, so a picture dropped or failed says whether it was to be one.
  OSStatus status = VTCompressionSessionEncodeFrame(encoder->session, picture,
                                                    CMTimeMake(timestamp_us, 1000000),
                                                    kCMTimeInvalid, options,
                                                    keyframe ? (void *)encoder : NULL, NULL);
  if (options) CFRelease(options);
  return status;
}

static OSStatus pool_picture(RiftVtEncoder *encoder, CVPixelBufferRef *picture) {
  CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(encoder->session);
  if (!pool) return kVTInvalidSessionErr;
  return CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, picture);
}

/// Whether `width` x `height` fitted into the session keeps its shape within
/// 2%, where the other platforms fill instead of drawing bars
/// (`resolution::letterbox`, `SHAPE_TOLERANCE`).
static int fills(const RiftVtEncoder *encoder, size_t width, size_t height) {
  if (width == 0 || height == 0) return 1;
  double scale = fmin((double)encoder->width / (double)width,
                      (double)encoder->height / (double)height);
  double fitted_w = fmin(round((double)width * scale), (double)encoder->width);
  double fitted_h = fmin(round((double)height * scale), (double)encoder->height);
  return (double)encoder->width - fitted_w <= (double)encoder->width * 0.02 &&
         (double)encoder->height - fitted_h <= (double)encoder->height * 0.02;
}

/// Letterboxes a picture whose shape is not the session's, and fills with one
/// near enough: a 3024x1964 screen in 1662x1080 got a faint dark row.
static void choose_scaling(RiftVtEncoder *encoder, CVPixelBufferRef source) {
  int letterbox = !fills(encoder, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source));
  if (letterbox == encoder->letterboxing) return;
  encoder->letterboxing = letterbox;
  VTSessionSetProperty(encoder->transfer, kVTPixelTransferPropertyKey_ScalingMode,
                       letterbox ? kVTScalingMode_Letterbox : kVTScalingMode_Normal);
}

static void forget_last(RiftVtEncoder *encoder) {
  if (encoder->last) {
    CVPixelBufferRelease(encoder->last);
    encoder->last = NULL;
  }
}

int32_t rift_vt_send_nv12(RiftVtEncoder *encoder, const uint8_t *nv12, int64_t timestamp_us,
                          int32_t keyframe) {
  CVPixelBufferRef picture = NULL;
  OSStatus status = pool_picture(encoder, &picture);
  if (status != noErr) return status;
  if (CVPixelBufferLockBaseAddress(picture, 0) != kCVReturnSuccess) {
    CVPixelBufferRelease(picture);
    return kVTPixelTransferNotSupportedErr;
  }
  size_t width = (size_t)encoder->width;
  size_t height = (size_t)encoder->height;
  uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(picture, 0);
  uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(picture, 1);
  size_t y_stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 0);
  size_t uv_stride = CVPixelBufferGetBytesPerRowOfPlane(picture, 1);
  for (size_t row = 0; row < height; row++) {
    memcpy(y + row * y_stride, nv12 + row * width, width);
  }
  const uint8_t *chroma = nv12 + width * height;
  for (size_t row = 0; row < height / 2; row++) {
    memcpy(uv + row * uv_stride, chroma + row * width, width);
  }
  CVPixelBufferUnlockBaseAddress(picture, 0);
  status = encode(encoder, picture, timestamp_us, keyframe);
  CVPixelBufferRelease(picture);
  // The worker keeps a memory picture to repeat itself.
  forget_last(encoder);
  return status;
}

int32_t rift_vt_send_surface(RiftVtEncoder *encoder, void *pixel_buffer, int64_t timestamp_us,
                             int32_t keyframe) {
  CVPixelBufferRef source = pixel_buffer;
  CVPixelBufferRef picture = NULL;
  if ((int32_t)CVPixelBufferGetWidth(source) == encoder->width &&
      (int32_t)CVPixelBufferGetHeight(source) == encoder->height &&
      CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
    picture = CVPixelBufferRetain(source);
  } else {
    if (!encoder->transfer) return kVTPixelTransferNotSupportedErr;
    choose_scaling(encoder, source);
    OSStatus status = pool_picture(encoder, &picture);
    if (status != noErr) return status;
    status = VTPixelTransferSessionTransferImage(encoder->transfer, source, picture);
    if (status != noErr) {
      CVPixelBufferRelease(picture);
      return status;
    }
  }
  OSStatus status = encode(encoder, picture, timestamp_us, keyframe);
  if (status == noErr) {
    forget_last(encoder);
    encoder->last = picture;
  } else {
    CVPixelBufferRelease(picture);
  }
  return status;
}

int32_t rift_vt_repeat(RiftVtEncoder *encoder, int64_t timestamp_us, int32_t keyframe) {
  if (!encoder->last) return RIFT_VT_NOTHING_KEPT;
  return encode(encoder, encoder->last, timestamp_us, keyframe);
}

void rift_vt_close(RiftVtEncoder *encoder) {
  if (!encoder) return;
  VTCompressionSessionCompleteFrames(encoder->session, kCMTimeInvalid);
  VTCompressionSessionInvalidate(encoder->session);
  CFRelease(encoder->session);
  if (encoder->transfer) {
    VTPixelTransferSessionInvalidate(encoder->transfer);
    CFRelease(encoder->transfer);
  }
  forget_last(encoder);
  free(encoder);
}

// ── Pictures from ScreenCaptureKit ────────────────────────────

void *rift_cv_retain(void *pixel_buffer) { return (void *)CVPixelBufferRetain(pixel_buffer); }

void rift_cv_release(void *pixel_buffer) { CVPixelBufferRelease(pixel_buffer); }

void rift_cv_size(void *pixel_buffer, uint32_t *width, uint32_t *height) {
  *width = (uint32_t)CVPixelBufferGetWidth(pixel_buffer);
  *height = (uint32_t)CVPixelBufferGetHeight(pixel_buffer);
}

const uint8_t *rift_cv_lock(void *pixel_buffer, uint32_t *stride) {
  if (CVPixelBufferGetPixelFormatType(pixel_buffer) != kCVPixelFormatType_32BGRA) return NULL;
  if (CVPixelBufferLockBaseAddress(pixel_buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
    return NULL;
  }
  *stride = (uint32_t)CVPixelBufferGetBytesPerRow(pixel_buffer);
  return CVPixelBufferGetBaseAddress(pixel_buffer);
}

void rift_cv_unlock(void *pixel_buffer) {
  CVPixelBufferUnlockBaseAddress(pixel_buffer, kCVPixelBufferLock_ReadOnly);
}
