// A chat video's first picture, for its card (av_clip.h): AVFoundation's
// image generator on an asset read through RiftAvLoader, which reads only as
// far as the file's index and that picture, then a JPEG of it.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>

#include <stdlib.h>
#include <string.h>

#import "av_loader.h"

// How long a poster may take before it is given up on: the app fetches what
// it reads, so a slow network is what makes it long.
static const int64_t kPosterWithin = 60;

int32_t rift_av_poster(RiftAvFile file, uint32_t longest, uint8_t **jpeg,
                       size_t *jpeg_size, char *why, size_t why_size) {
  @autoreleasepool {
    *jpeg = NULL;
    *jpeg_size = 0;
    RiftAvLoader *loader = [[RiftAvLoader alloc] initWithFile:file];
    if (loader == nil) {
      RiftAvSay(why, why_size, @"No loader for the file");
      return -1;
    }
    AVURLAsset *asset = [loader asset];
    AVAssetImageGenerator *generator =
        [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(longest, longest);
    // The first picture that can be shown on its own: no decoding up to an
    // exact time.
    generator.requestedTimeToleranceBefore = kCMTimeZero;
    generator.requestedTimeToleranceAfter = kCMTimePositiveInfinity;

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block CGImageRef image = NULL;
    __block NSError *failure = nil;
    [generator generateCGImageAsynchronouslyForTime:kCMTimeZero
                                  completionHandler:^(CGImageRef made, CMTime actual,
                                                      NSError *error) {
                                    if (made != NULL) image = CGImageRetain(made);
                                    failure = error;
                                    dispatch_semaphore_signal(done);
                                  }];
    if (dispatch_semaphore_wait(
            done, dispatch_time(DISPATCH_TIME_NOW, kPosterWithin * NSEC_PER_SEC)) != 0) {
      // Cancelled, it still answers, and only then is |image| settled.
      [generator cancelAllCGImageGeneration];
      [loader stop];
      dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
      if (image != NULL) CGImageRelease(image);
      RiftAvSay(why, why_size, @"The first picture took too long");
      return -1;
    }
    [loader stop];
    if (image == NULL) {
      RiftAvSay(why, why_size,
                failure.localizedDescription ?: @"No picture in the file");
      return -1;
    }
    NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    NSData *encoded = [picture representationUsingType:NSBitmapImageFileTypeJPEG
                                            properties:@{
                                              NSImageCompressionFactor : @0.8,
                                            }];
    if (encoded.length == 0) {
      RiftAvSay(why, why_size, @"The picture would not become a JPEG");
      return -1;
    }
    uint8_t *out = malloc(encoded.length);
    if (out == NULL) {
      RiftAvSay(why, why_size, @"No memory for the picture");
      return -1;
    }
    memcpy(out, encoded.bytes, encoded.length);
    *jpeg = out;
    *jpeg_size = encoded.length;
    return 0;
  }
}

void rift_av_free(void *memory) { free(memory); }
