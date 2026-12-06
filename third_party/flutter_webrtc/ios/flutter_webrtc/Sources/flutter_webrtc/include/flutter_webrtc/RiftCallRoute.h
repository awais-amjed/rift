// RIFT PATCH 8: the call's mic and speakers on the Mac.
// See RIFT_PATCHES.md.
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <WebRTC/WebRTC.h>

NS_ASSUME_NONNULL_BEGIN

/// Where the call's audio is recorded and played on the Mac.
///
/// The Mac's call runs on WebRTC's CoreAudio device module (patch 7), which
/// opens the mic and the speakers each on its own device. It names devices by
/// their place in its list ("default" first, then CoreAudio's numeric ids,
/// which change when a device comes back), so Rift names them by CoreAudio
/// UID, as it did before, and this translates. The module takes a device only
/// while that side is stopped, so a pick mid-call stops and restarts that side
/// alone. The module moves a side whose device goes to the default; this moves
/// it back when the device returns.
@interface RiftCallRoute : NSObject

+ (instancetype)shared;

/// Takes over [module]: both sides on the system default until asked.
- (void)attach:(RTCAudioDeviceModule*)module;

/// The module's devices, each `{deviceId, label}`, the default entry as
/// "default" and every other by its CoreAudio UID.
- (NSArray<NSDictionary*>*)devices:(BOOL)input;

/// Asks for [deviceId] ("default", or a CoreAudio UID) as the call's mic or
/// output, and calls [done] on the main queue with nil once the module has
/// it, or with why not: no such device there.
- (void)want:(NSString*)deviceId
       input:(BOOL)isInput
        done:(void (^_Nullable)(NSString* _Nullable refusal))done;

@end

NS_ASSUME_NONNULL_END
#endif
