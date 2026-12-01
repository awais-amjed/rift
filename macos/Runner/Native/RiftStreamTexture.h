// A picture Rust hands over — a watched share's or a chat video's — shown in
// a texture Flutter draws (`Texture` in Dart), as the Linux and Windows
// runners do (linux/runner/stream_texture.cc, windows/runner/stream_texture.cpp).
//
// The Rust library keeps the newest picture of each texture
// (rust/src/watching/frames.rs) and calls the mark function this gives Dart
// when one arrives; Flutter then asks for the texture on its next frame, on
// the raster thread (`copyPixelBuffer`), which borrows the picture through
// Rust's lock and unlock (`rift_watch_frame_lock`, whose addresses Dart hands
// over on `create`). Flutter's Mac engine draws an IOSurface-backed pixel
// buffer in NV12 or BGRA on the GPU, so that is what each picture becomes: one
// VideoToolbox decoded, or AVFoundation made for a chat video, is handed on as
// it is; three I420 planes in memory (libvpx, dav1d) are copied into a pooled
// NV12 buffer of the texture's own. A picture that cannot be drawn is handed
// back saying so, and the app watches through the call instead.
//
// The `rift/stream_texture` channel: `create` {lock, unlock} answers
// {textureId, mark, takesGpuPictures}; `dispose` {textureId} lets one go,
// after Rust has stopped marking it.
#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

@interface RiftStreamTexture : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
