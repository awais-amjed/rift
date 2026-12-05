#import "RiftStreamTexture.h"

#import <CoreVideo/CoreVideo.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <set>

namespace {

// rust/src/watching/frames.rs, `WatchPlanes`: the same fields in the same
// order, `#[repr(C)]` there. The offsets are pinned by a test on that side.
struct WatchPlanes {
  uint32_t width, height;
  const uint8_t* y;
  const uint8_t* u;
  const uint8_t* v;
  uint32_t stride_y, stride_u, stride_v;
  // kInMemory: the three I420 planes above. kInPixelBuffer: |picture| is a
  // CVPixelBufferRef. The other kinds (DMA-BUF layers, CUDA, D3D11) are
  // Linux's and Windows', never sent here.
  uint32_t kind;
  uint32_t formats[2];
  int32_t fds[2];
  uint32_t offsets[2], pitches[2];
  uint64_t modifiers[2];
  // 1 for full range rather than limited; the matrix is BT.601's for every
  // picture libwebrtc decodes, which is the one Flutter draws NV12 with.
  uint32_t matrix, full_range;
  const void* picture;
  void* copy_to_gl;
  void* gl_close;
  void* texture;
  uint32_t slice;
};
static_assert(offsetof(WatchPlanes, y) == 8, "frames.rs moved");
static_assert(offsetof(WatchPlanes, stride_y) == 32, "frames.rs moved");
static_assert(offsetof(WatchPlanes, kind) == 44, "frames.rs moved");
static_assert(offsetof(WatchPlanes, matrix) == 96, "frames.rs moved");
static_assert(offsetof(WatchPlanes, full_range) == 100, "frames.rs moved");
static_assert(offsetof(WatchPlanes, picture) == 104, "frames.rs moved");
static_assert(offsetof(WatchPlanes, slice) == 136, "frames.rs moved");
static_assert(sizeof(WatchPlanes) == 144, "frames.rs moved");

constexpr uint32_t kInMemory = 0;
constexpr uint32_t kInPixelBuffer = 4;
using LockFn = int32_t (*)(uint64_t, WatchPlanes*);
// |drawn| is 0 when a picture could not be drawn, which gives up on drawing
// the share here (rust/src/watching/frames.rs).
using UnlockFn = void (*)(uint64_t, int32_t drawn);

// Pictures handed to Flutter that stay held, newest first. Flutter makes
// Metal textures of a pixel buffer's IOSurface and lets the buffer go at
// once, and the GPU may still be drawing a frame or two behind. Held, a
// buffer cannot go back to its pool (ours or VideoToolbox's) and be written
// while it is drawn.
constexpr int kHeld = 3;

// Seconds a texture is kept after it is let go (|dispose|): well past the
// frame being drawn then.
constexpr int64_t kKeptAfterDispose = 5;

// Flutter's textures, for marking them from Rust's thread.
NSObject<FlutterTextureRegistry>* registry = nil;

// The textures Rust may mark, by id. A texture leaves before it is let go, so
// a mark that finds nothing is a share already stopped.
std::mutex live_mutex;
std::set<int64_t> live;

// The pixel formats Flutter's Mac engine draws (FlutterExternalTexture.mm):
// NV12 in either range, as BT.601, and BGRA.
bool Drawable(OSType format) {
  return format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
         format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
         format == kCVPixelFormatType_32BGRA;
}

// What every buffer this file makes is: on an IOSurface, which Flutter makes
// Metal textures of without a copy.
NSDictionary* BufferAttributes(OSType format, uint32_t width,
                               uint32_t height) {
  return @{
    (id)kCVPixelBufferPixelFormatTypeKey : @(format),
    (id)kCVPixelBufferWidthKey : @(width),
    (id)kCVPixelBufferHeightKey : @(height),
    (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
    (id)kCVPixelBufferMetalCompatibilityKey : @YES,
  };
}

}  // namespace

// Rust's "a new picture is waiting" for texture |id|, from its own thread.
// Marking goes to the engine's embedder API, which posts to the raster thread
// and is safe from any thread.
// A pool of its own: Rust's thread has none it drains, and an engine that
// autoreleased here would leak a little with every picture.
extern "C" void rift_stream_texture_mark(uint64_t id) {
  @autoreleasepool {
    std::lock_guard<std::mutex> hold(live_mutex);
    if (live.count(static_cast<int64_t>(id)) != 0) {
      [registry textureFrameAvailable:static_cast<int64_t>(id)];
    }
  }
}

// One texture. Everything but |textureId| is touched only on the raster
// thread, in |copyPixelBuffer|, and when it goes.
@interface RiftStreamPicture : NSObject <FlutterTexture>
- (instancetype)initWithLock:(LockFn)lock unlock:(UnlockFn)unlock;
@property(atomic) int64_t textureId;
@end

@implementation RiftStreamPicture {
  LockFn _lock;
  UnlockFn _unlock;
  CVPixelBufferRef _held[kHeld];
  CVPixelBufferPoolRef _pool;
  uint32_t _poolWidth, _poolHeight;
  OSType _poolFormat;
  CVPixelBufferRef _black;
  BOOL _toldUndrawable;
}

- (instancetype)initWithLock:(LockFn)lock unlock:(UnlockFn)unlock {
  if ((self = [super init])) {
    _lock = lock;
    _unlock = unlock;
  }
  return self;
}

- (void)dealloc {
  for (CVPixelBufferRef& held : _held) {
    if (held != NULL) CVPixelBufferRelease(held);
    held = NULL;
  }
  if (_pool != NULL) CVPixelBufferPoolRelease(_pool);
  if (_black != NULL) CVPixelBufferRelease(_black);
}

// Flutter, on the raster thread, after a mark (and whenever it has no picture
// of this texture): the newest picture, or the last one again when none came
// since. Never NULL once anything was shown, since Flutter draws nothing for
// a NULL.
- (CVPixelBufferRef _Nullable)copyPixelBuffer {
  const uint64_t id = static_cast<uint64_t>(self.textureId);
  WatchPlanes planes{};
  if (id != 0 && _lock(id, &planes) == 1) {
    // Handed back undrawn where it cannot be: a share is then watched
    // through the call, and a chat video says it has no surface.
    CVPixelBufferRef next = [self pictureOf:planes];
    _unlock(id, next != NULL ? 1 : 0);
    if (next != NULL) [self hold:next];
  }
  CVPixelBufferRef shown = _held[0] != NULL ? _held[0] : [self black];
  return shown != NULL ? CVPixelBufferRetain(shown) : NULL;
}

// A new reference to what |p| holds, as Flutter draws it; NULL when it
// cannot be drawn.
- (CVPixelBufferRef)pictureOf:(const WatchPlanes&)p {
  if (p.kind == kInPixelBuffer && p.picture != NULL) {
    CVPixelBufferRef buffer =
        static_cast<CVPixelBufferRef>(const_cast<void*>(p.picture));
    const OSType format = CVPixelBufferGetPixelFormatType(buffer);
    if (!Drawable(format)) {
      if (!_toldUndrawable) {
        NSLog(@"stream texture: a picture in format 0x%08x cannot be drawn",
              static_cast<unsigned>(format));
        _toldUndrawable = YES;
      }
      return NULL;
    }
    return CVPixelBufferRetain(buffer);
  }
  if (p.kind == kInMemory) return [self copied:p];
  return NULL;
}

// |p|'s I420 planes copied into an NV12 buffer of the pool's: Y as it is, U
// and V side by side. NULL when there is nothing to copy or no buffer.
- (CVPixelBufferRef)copied:(const WatchPlanes&)p {
  if (p.width == 0 || p.height == 0 || p.y == NULL || p.u == NULL ||
      p.v == NULL) {
    return NULL;
  }
  const OSType format = p.full_range != 0
                            ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
  if (![self poolFor:format width:p.width height:p.height]) return NULL;
  CVPixelBufferRef out = NULL;
  if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pool, &out) !=
      kCVReturnSuccess) {
    return NULL;
  }
  if (CVPixelBufferLockBaseAddress(out, 0) != kCVReturnSuccess) {
    CVPixelBufferRelease(out);
    return NULL;
  }
  // Bounded by the buffer as well as the picture: an odd size relies on
  // Core Video rounding the chroma plane up, which nothing promises.
  uint8_t* luma = static_cast<uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(out, 0));
  const size_t luma_stride = CVPixelBufferGetBytesPerRowOfPlane(out, 0);
  const size_t luma_rows =
      std::min<size_t>(p.height, CVPixelBufferGetHeightOfPlane(out, 0));
  const size_t luma_width = std::min<size_t>(p.width, luma_stride);
  for (size_t row = 0; row < luma_rows; row++) {
    std::memcpy(luma + row * luma_stride, p.y + row * p.stride_y, luma_width);
  }
  uint8_t* chroma =
      static_cast<uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(out, 1));
  const size_t chroma_stride = CVPixelBufferGetBytesPerRowOfPlane(out, 1);
  const uint32_t cw = static_cast<uint32_t>(
      std::min<size_t>((p.width + 1) / 2, chroma_stride / 2));
  const uint32_t ch = static_cast<uint32_t>(
      std::min<size_t>((p.height + 1) / 2, CVPixelBufferGetHeightOfPlane(out, 1)));
  for (uint32_t row = 0; row < ch; row++) {
    const uint8_t* u = p.u + size_t{row} * p.stride_u;
    const uint8_t* v = p.v + size_t{row} * p.stride_v;
    uint8_t* uv = chroma + row * chroma_stride;
    for (uint32_t i = 0; i < cw; i++) {
      uv[2 * i] = u[i];
      uv[2 * i + 1] = v[i];
    }
  }
  CVPixelBufferUnlockBaseAddress(out, 0);
  return out;
}

// A pool of |format| buffers at the picture's size, made again when either
// changes. Buffers already handed out keep their own references.
- (BOOL)poolFor:(OSType)format width:(uint32_t)width height:(uint32_t)height {
  if (_pool != NULL && _poolFormat == format && _poolWidth == width &&
      _poolHeight == height) {
    return YES;
  }
  if (_pool != NULL) {
    CVPixelBufferPoolRelease(_pool);
    _pool = NULL;
  }
  NSDictionary* pool = @{
    (id)kCVPixelBufferPoolMinimumBufferCountKey : @(kHeld + 1),
  };
  if (CVPixelBufferPoolCreate(
          kCFAllocatorDefault, (__bridge CFDictionaryRef)pool,
          (__bridge CFDictionaryRef)BufferAttributes(format, width, height),
          &_pool) != kCVReturnSuccess) {
    _pool = NULL;
    return NO;
  }
  _poolFormat = format;
  _poolWidth = width;
  _poolHeight = height;
  return YES;
}

// Takes over |next|'s reference as the picture shown now.
- (void)hold:(CVPixelBufferRef)next {
  if (_held[kHeld - 1] != NULL) CVPixelBufferRelease(_held[kHeld - 1]);
  for (int i = kHeld - 1; i > 0; i--) _held[i] = _held[i - 1];
  _held[0] = next;
}

// Before the first picture: a small black one, so Flutter has something to
// show.
- (CVPixelBufferRef)black {
  if (_black != NULL) return _black;
  const OSType format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
  CVPixelBufferRef made = NULL;
  if (CVPixelBufferCreate(
          kCFAllocatorDefault, 2, 2, format,
          (__bridge CFDictionaryRef)BufferAttributes(format, 2, 2),
          &made) != kCVReturnSuccess) {
    return NULL;
  }
  if (CVPixelBufferLockBaseAddress(made, 0) != kCVReturnSuccess) {
    CVPixelBufferRelease(made);
    return NULL;
  }
  // Limited range: black is Y 16, and no colour is U and V at 128.
  const int fill[2] = {16, 128};
  for (size_t plane = 0; plane < 2; plane++) {
    std::memset(CVPixelBufferGetBaseAddressOfPlane(made, plane), fill[plane],
                CVPixelBufferGetBytesPerRowOfPlane(made, plane) *
                    CVPixelBufferGetHeightOfPlane(made, plane));
  }
  CVPixelBufferUnlockBaseAddress(made, 0);
  _black = made;
  return _black;
}

@end

@implementation RiftStreamTexture {
  // Every texture made and not yet let go, by id: they live here between
  // |create| and |dispose|.
  NSMutableDictionary<NSNumber*, RiftStreamPicture*>* _textures;
}

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  registry = registrar.textures;
  RiftStreamTexture* instance = [[RiftStreamTexture alloc] init];
  instance->_textures = [NSMutableDictionary dictionary];
  FlutterMethodChannel* channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/stream_texture"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  NSDictionary* args = [call.arguments isKindOfClass:[NSDictionary class]]
                           ? call.arguments
                           : nil;
  if (args == nil) {
    result([FlutterError errorWithCode:@"bad-args"
                               message:@"expected a map"
                               details:nil]);
  } else if ([call.method isEqualToString:@"create"]) {
    result([self create:args]);
  } else if ([call.method isEqualToString:@"dispose"]) {
    result([self dispose:args]);
  } else {
    result(FlutterMethodNotImplemented);
  }
}

- (id)create:(NSDictionary*)args {
  NSNumber* lock = args[@"lock"];
  NSNumber* unlock = args[@"unlock"];
  if (![lock isKindOfClass:[NSNumber class]] ||
      ![unlock isKindOfClass:[NSNumber class]] || lock.longLongValue == 0 ||
      unlock.longLongValue == 0) {
    return [FlutterError errorWithCode:@"bad-args"
                               message:@"create needs Rust's lock and unlock"
                               details:nil];
  }
  RiftStreamPicture* picture = [[RiftStreamPicture alloc]
      initWithLock:reinterpret_cast<LockFn>(
                       static_cast<intptr_t>(lock.longLongValue))
            unlock:reinterpret_cast<UnlockFn>(
                       static_cast<intptr_t>(unlock.longLongValue))];
  const int64_t id = [registry registerTexture:picture];
  if (id == 0) {
    return [FlutterError errorWithCode:@"register"
                               message:@"Flutter refused the texture"
                               details:nil];
  }
  picture.textureId = id;
  _textures[@(id)] = picture;
  {
    std::lock_guard<std::mutex> hold(live_mutex);
    live.insert(id);
  }
  return @{
    @"textureId" : @(id),
    @"mark" : @(reinterpret_cast<intptr_t>(&rift_stream_texture_mark)),
    // A picture decoded on the GPU is an IOSurface here, which is what this
    // draws.
    @"takesGpuPictures" : @YES,
  };
}

- (id)dispose:(NSDictionary*)args {
  NSNumber* key = args[@"textureId"];
  if (![key isKindOfClass:[NSNumber class]]) {
    return [FlutterError errorWithCode:@"bad-args"
                               message:@"dispose needs a textureId"
                               details:nil];
  }
  const int64_t id = key.longLongValue;
  RiftStreamPicture* picture = _textures[@(id)];
  if (picture == nil) return nil;
  [_textures removeObjectForKey:@(id)];
  {
    std::lock_guard<std::mutex> hold(live_mutex);
    live.erase(id);
  }
  [registry unregisterTexture:id];
  // Kept a while longer. The engine's own unregistering is a task posted to
  // the raster thread, which may be inside |copyPixelBuffer| for it now; and
  // its address is its id, so kept, that id is not handed to the next
  // texture, and a decode still finishing for this share cannot land there.
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, kKeptAfterDispose * NSEC_PER_SEC),
      dispatch_get_main_queue(), ^{
        (void)picture;
      });
  return nil;
}

@end
