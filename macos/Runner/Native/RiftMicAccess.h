#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

/// Asks macOS for the microphone and answers once the person has (Dart's
/// MicAccess, on `rift/mic_access`), so a call connects only after the
/// question is settled. Left to the call, the question came from inside the
/// connect, while libwebrtc's audio device opened the mic: coreaudiod holds
/// that open until the prompt is answered, and WebRTC's worker thread with it.
@interface RiftMicAccess : NSObject <FlutterPlugin>
@end

NS_ASSUME_NONNULL_END
