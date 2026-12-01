// A file AVFoundation reads from Rust's memory rather than from disk: an
// asset whose resource loader answers each range it asks for (av_clip.h).
#import <AVFoundation/AVFoundation.h>

#include "av_clip.h"

NS_ASSUME_NONNULL_BEGIN

@interface RiftAvLoader : NSObject <AVAssetResourceLoaderDelegate>

// Takes |file|: it is released when the loader goes.
- (instancetype)initWithFile:(RiftAvFile)file;

// An asset that reads through this loader. The asset holds its loader only
// weakly, so whoever keeps the asset keeps the loader too.
- (AVURLAsset *)asset;

// No more reads begin; those running end with the file's close.
- (void)stop;

@end

// Copies |message| into |why|, cut to fit, ended by a 0.
void RiftAvSay(char *_Nullable why, size_t why_size, NSString *message);

NS_ASSUME_NONNULL_END
