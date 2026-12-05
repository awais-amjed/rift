// RIFT PATCH 8: the call's mic and speakers on two devices, on the Mac.
// See RIFT_PATCHES.md.
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <WebRTC/WebRTC.h>

NS_ASSUME_NONNULL_BEGIN

/// Where the call's audio is recorded and played, on the Mac.
///
/// With Apple's voice processing off (patch 7), WebRTC's AVAudioEngine has
/// one device unit for both directions, so naming the mic and then the
/// speakers moved the mic onto the speakers, and a mic on another device than
/// the output never opened (-3010). WebRTC's device module cannot be given a
/// device that joins the two either: it lists no aggregate, virtual or unknown
/// device. So the module stays on the system default (macOS joins its
/// default mic and speakers itself), and this, as the module's observer, puts
/// each engine it makes on the route before the engine is wired: the one
/// device when both are on it, or else a private aggregate of the two that
/// only Rift sees.
@interface RiftCallRoute : NSObject <RTCAudioDeviceModuleDelegate>

+ (instancetype)shared;

/// Becomes [module]'s observer, passing every event on to [inner].
- (void)observe:(RTCAudioDeviceModule*)module
       forwarding:(id<RTCAudioDeviceModuleDelegate> _Nullable)inner;

/// Asks for [deviceId] ("default", or a CoreAudio UID) as the call's mic or
/// output, and calls [done] on the main queue once the route has it, with
/// nil; or, with nothing changed, why it cannot: no such device there, or no
/// route that records from the mic asked for.
- (void)want:(NSString*)deviceId
       input:(BOOL)isInput
        done:(void (^_Nullable)(NSString* _Nullable refusal))done;

/// Whether a device the module lists is an aggregate, never offered to a
/// person: Rift's own and the one macOS makes for the defaults.
+ (BOOL)hides:(NSString*)deviceId;

@end

NS_ASSUME_NONNULL_END
#endif
