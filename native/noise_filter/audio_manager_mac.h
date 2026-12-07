// flutter_webrtc's AudioManager on the Mac, as the noise filter and the clip
// tap reach it (noise_filter_mac.mm, call_clip_mac.mm).
//
// flutter_webrtc builds the Mac's peer connection factory on its
// AudioManager's audio processing module, and hands that module's capture
// post-processing and render pre-processing to two AudioProcessingAdapters,
// each calling every object added to it with WebRTC's RTCAudioBuffer, 10 ms
// at a time. These files are built into the Rust library (rust/build.rs),
// apart from the plugin, so neither flutter_webrtc's headers nor WebRTC's are
// on their path: what they call is declared here, and the manager is found
// by its name at run time.
#ifndef RIFT_NOISE_FILTER_AUDIO_MANAGER_MAC_H_
#define RIFT_NOISE_FILTER_AUDIO_MANAGER_MAC_H_

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// WebRTC's RTCAudioBuffer: libwebrtc's own buffer, valid only for the call
// it is handed over in. Each channel is `frames` floats in its S16 range.
@protocol RiftAudioBuffer <NSObject>
@property(nonatomic, readonly) size_t channels;
@property(nonatomic, readonly) size_t frames;
- (float*)rawBufferForChannel:(size_t)channel;
@end

// flutter_webrtc's ExternalAudioProcessingDelegate, which an
// AudioProcessingAdapter calls on libwebrtc's audio thread, under a lock of
// its own: never two of these at once.
@protocol RiftAudioProcessing <NSObject>
- (void)audioProcessingInitializeWithSampleRate:(size_t)sampleRateHz
                                       channels:(size_t)channels;
- (void)audioProcessingProcess:(id<RiftAudioBuffer>)audioBuffer;
- (void)audioProcessingRelease;
@end

// flutter_webrtc's AudioProcessingAdapter.
@protocol RiftAudioProcessingAdapter <NSObject>
- (void)addProcessing:(id<RiftAudioProcessing>)processor;
@end

// flutter_webrtc's AudioManager.
@protocol RiftAudioManager <NSObject>
+ (id)sharedInstance;
@end

// The AudioManager's adapter `property` names (capturePostProcessingAdapter
// or renderPreProcessingAdapter), or nil when the app has no flutter_webrtc
// AudioManager answering as expected. Making the manager makes the module
// the factory is later built on, so this may run before the factory exists.
static inline id<RiftAudioProcessingAdapter> _Nullable RiftAudioManagerAdapter(
    SEL property) {
  Class<RiftAudioManager> manager_class =
      (Class<RiftAudioManager>)NSClassFromString(@"AudioManager");
  if (manager_class == nil ||
      ![manager_class respondsToSelector:@selector(sharedInstance)]) {
    return nil;
  }
  id manager = [manager_class sharedInstance];
  if (manager == nil || ![manager respondsToSelector:property]) return nil;
  id adapter = [manager valueForKey:NSStringFromSelector(property)];
  if (adapter == nil || ![adapter respondsToSelector:@selector(addProcessing:)]) {
    return nil;
  }
  return (id<RiftAudioProcessingAdapter>)adapter;
}

NS_ASSUME_NONNULL_END

#endif  // RIFT_NOISE_FILTER_AUDIO_MANAGER_MAC_H_
