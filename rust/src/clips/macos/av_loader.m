#import "av_loader.h"

#include <stdatomic.h>

// What one read asks Rust for: the size of a block of Rust's file
// (source.rs), so each is one ask of the app.
static const uint64_t kChunk = 512 * 1024;

// A scheme of Rift's own: AVFoundation hands a URL it cannot load to the
// resource loader.
static NSString *const kUrl = @"rift-clip://memory/file";

void RiftAvSay(char *why, size_t why_size, NSString *message) {
  if (why == NULL || why_size == 0) return;
  const char *text = message.UTF8String;
  if (text == NULL) text = "";
  strlcpy(why, text, why_size);
}

@implementation RiftAvLoader {
  RiftAvFile _file;
  NSString *_type;
  dispatch_queue_t _callbacks;
  dispatch_queue_t _reads;
  atomic_bool _stopped;
}

- (instancetype)initWithFile:(RiftAvFile)file {
  if ((self = [super init])) {
    _file = file;
    _type = file.type != NULL ? @(file.type) : @"public.mpeg-4";
    _file.type = NULL;
    _callbacks = dispatch_queue_create("app.rift.clip.loader", DISPATCH_QUEUE_SERIAL);
    // Each request is answered on its own: one may wait for the app while
    // another, for the file's index at its end, is what playing waits for.
    _reads = dispatch_queue_create("app.rift.clip.reads", DISPATCH_QUEUE_CONCURRENT);
    atomic_init(&_stopped, false);
  } else {
    file.release(file.file);
  }
  return self;
}

- (void)dealloc {
  _file.release(_file.file);
}

- (AVURLAsset *)asset {
  AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL URLWithString:kUrl]
                                          options:nil];
  [asset.resourceLoader setDelegate:self queue:_callbacks];
  return asset;
}

- (void)stop {
  atomic_store(&_stopped, true);
}

- (BOOL)resourceLoader:(AVAssetResourceLoader *)resourceLoader
    shouldWaitForLoadingOfRequestedResource:
        (AVAssetResourceLoadingRequest *)request {
  if (atomic_load(&_stopped)) return NO;
  dispatch_async(_reads, ^{
    @autoreleasepool {
      [self answer:request];
    }
  });
  return YES;
}

// Fills |request| from the file: what kind it is, and the bytes it asks for,
// a chunk at a time, until it is answered or cancelled.
- (void)answer:(AVAssetResourceLoadingRequest *)request {
  AVAssetResourceLoadingContentInformationRequest *info =
      request.contentInformationRequest;
  if (info != nil) {
    NSArray<NSString *> *allowed = info.allowedContentTypes;
    if (allowed.count > 0 && ![allowed containsObject:_type]) {
      // Setting a type it did not allow throws.
      [request finishLoadingWithError:[NSError
                                          errorWithDomain:AVFoundationErrorDomain
                                                     code:AVErrorFileFormatNotRecognized
                                                 userInfo:nil]];
      return;
    }
    info.contentType = _type;
    info.contentLength = (long long)_file.length;
    info.byteRangeAccessSupported = YES;
  }
  AVAssetResourceLoadingDataRequest *data = request.dataRequest;
  if (data == nil) {
    [request finishLoading];
    return;
  }
  uint64_t from = (uint64_t)MAX(data.currentOffset, 0);
  uint64_t end = _file.length;
  if (!data.requestsAllDataToEndOfResource) {
    end = MIN(end, (uint64_t)data.requestedOffset + (uint64_t)data.requestedLength);
  }
  while (from < end) {
    if (request.isCancelled || atomic_load(&_stopped)) return;
    const uint64_t want = MIN(end - from, kChunk);
    NSMutableData *chunk = [NSMutableData dataWithLength:(NSUInteger)want];
    const int64_t got = _file.read(_file.file, from, chunk.mutableBytes, want);
    if (got < 0) {
      if (!request.isCancelled) {
        [request finishLoadingWithError:
                     [NSError errorWithDomain:NSPOSIXErrorDomain
                                         code:got == -1 ? ECANCELED : EIO
                                     userInfo:nil]];
      }
      return;
    }
    if (got == 0) break;
    chunk.length = (NSUInteger)got;
    [data respondWithData:chunk];
    from += (uint64_t)got;
  }
  if (!request.isCancelled) [request finishLoading];
}

@end
