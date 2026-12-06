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
/// alone.
///
/// This is the only thing that moves a side: to its pick, to the default when
/// the pick goes or the default changes, and back when the pick returns.
/// Rift's WebRTC.framework keeps the module from moving one itself, which it
/// did on CoreAudio's own thread while this moved the same side. Each step is
/// a call on WebRTC's worker thread; WebRTC's own start or stop of a side (a
/// mute) can still land between two of them.
@interface RiftCallRoute : NSObject

+ (instancetype)shared;

/// Takes over [module]. It lists no devices yet: WebRTC sets it up with the
/// first peer connection ([callConnectionMade]).
- (void)attach:(RTCAudioDeviceModule*)module;

/// A peer connection was made. The first after none sets the module up
/// afresh, both sides on the default (after the first call of a run, or
/// LiveKit's full reconnect), so both are pointed at their picks again, or
/// moved there if WebRTC started one first.
- (void)callConnectionMade;

/// The module's devices, each `{deviceId, label}`, the default entry as
/// "default" and every other by its CoreAudio UID.
- (NSArray<NSDictionary*>*)devices:(BOOL)input;

/// Asks for [deviceId] ("default", or a CoreAudio UID) as the call's mic or
/// output, and calls [done] on the main queue with nil once the module has
/// it, or with why not: no such device there, or the side would not start on
/// it (the side is then on the default, and the pick dropped).
- (void)want:(NSString*)deviceId
       input:(BOOL)isInput
        done:(void (^_Nullable)(NSString* _Nullable refusal))done;

@end

NS_ASSUME_NONNULL_END
#endif
