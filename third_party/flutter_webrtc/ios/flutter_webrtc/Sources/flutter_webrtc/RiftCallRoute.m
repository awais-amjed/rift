// RIFT PATCH 8: the call's mic and speakers on two devices, on the Mac.
// See RIFT_PATCHES.md and RiftCallRoute.h.
#import "RiftCallRoute.h"

#if TARGET_OS_OSX
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <os/log.h>
#import <unistd.h>

static NSString* const kRouteUIDPrefix = @"com.codingfries.rift.call-route.";
static NSString* const kDefaultsAggregatePrefix = @"CADefaultDeviceAggregate";

#define SAY(...) \
  os_log(OS_LOG_DEFAULT, "Rift call route: %{public}@", [NSString stringWithFormat:__VA_ARGS__])

// ── CoreAudio ──────────────────────────────────────────────

static AudioObjectPropertyAddress Global(AudioObjectPropertySelector selector) {
  return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeGlobal,
                                      kAudioObjectPropertyElementMain};
}

static AudioObjectID DeviceForUID(NSString* uid) {
  if (uid == nil) return kAudioObjectUnknown;
  CFStringRef key = (__bridge CFStringRef)uid;
  AudioObjectID device = kAudioObjectUnknown;
  AudioValueTranslation translation = {&key, sizeof(key), &device, sizeof(device)};
  UInt32 size = sizeof(translation);
  AudioObjectPropertyAddress address = Global(kAudioHardwarePropertyDeviceForUID);
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size,
                                 &translation) != noErr) {
    return kAudioObjectUnknown;
  }
  return device;
}

static NSString* _Nullable UIDOf(AudioObjectID device) {
  if (device == kAudioObjectUnknown) return nil;
  CFStringRef uid = NULL;
  UInt32 size = sizeof(uid);
  AudioObjectPropertyAddress address = Global(kAudioDevicePropertyDeviceUID);
  if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &uid) != noErr || !uid) {
    return nil;
  }
  return (__bridge_transfer NSString*)uid;
}

static BOOL HasStreams(AudioObjectID device, BOOL input) {
  if (device == kAudioObjectUnknown) return NO;
  AudioObjectPropertyAddress address = {
      kAudioDevicePropertyStreams,
      input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
      kAudioObjectPropertyElementMain};
  UInt32 size = 0;
  return AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &size) == noErr && size > 0;
}

/// [uid] while it is there and goes that way, else nil.
static NSString* _Nullable Present(NSString* _Nullable uid, BOOL input) {
  return HasStreams(DeviceForUID(uid), input) ? uid : nil;
}

static NSString* _Nullable DefaultUID(BOOL input) {
  AudioObjectID device = kAudioObjectUnknown;
  UInt32 size = sizeof(device);
  AudioObjectPropertyAddress address = Global(input ? kAudioHardwarePropertyDefaultInputDevice
                                                    : kAudioHardwarePropertyDefaultOutputDevice);
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) !=
      noErr) {
    return nil;
  }
  return UIDOf(device);
}

static Float64 RateOf(NSString* uid) {
  Float64 rate = 0;
  UInt32 size = sizeof(rate);
  AudioObjectPropertyAddress address = Global(kAudioDevicePropertyNominalSampleRate);
  AudioObjectGetPropertyData(DeviceForUID(uid), &address, 0, NULL, &size, &rate);
  return rate;
}

// ── The route ──────────────────────────────────────────────

@implementation RiftCallRoute {
  dispatch_queue_t _queue;
  NSString* _wantedIn;   // nil: the system default
  NSString* _wantedOut;  // nil: the system default
  NSString* _applied;    // the route in force
  AudioObjectID _device;     // where the engine goes; unknown: its own default
  AudioObjectID _aggregate;  // ours, while the route is one
  __weak AVAudioEngine* _engine;
  __weak id<RTCAudioDeviceModuleDelegate> _inner;
  NSUInteger _made;
  NSUInteger _recheck;
  BOOL _listening;
}

+ (instancetype)shared {
  static RiftCallRoute* route;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    route = [[RiftCallRoute alloc] init];
  });
  return route;
}

- (instancetype)init {
  if (self = [super init]) {
    _queue = dispatch_queue_create("rift.call-route", DISPATCH_QUEUE_SERIAL);
    _applied = @"default";
  }
  return self;
}

+ (BOOL)hides:(NSString*)deviceId {
  return [deviceId hasPrefix:kRouteUIDPrefix] || [deviceId hasPrefix:kDefaultsAggregatePrefix];
}

- (void)observe:(RTCAudioDeviceModule*)module
       forwarding:(id<RTCAudioDeviceModuleDelegate> _Nullable)inner {
  _inner = inner;
  module.observer = self;
}

- (void)want:(NSString*)deviceId input:(BOOL)isInput done:(void (^)(BOOL))done {
  dispatch_async(_queue, ^{
    BOOL isDefault = [deviceId isEqualToString:@"default"];
    BOOL found = isDefault || Present(deviceId, isInput) != nil;
    if (found) {
      if (isInput) {
        self->_wantedIn = isDefault ? nil : deviceId;
      } else {
        self->_wantedOut = isDefault ? nil : deviceId;
      }
      [self listen];
      [self apply];
    }
    if (done) {
      dispatch_async(dispatch_get_main_queue(), ^{
        done(found);
      });
    }
  });
}

/// Devices coming or going, or a default moving, can change the route: a
/// chosen device gone means its default, and an aggregate made with a default
/// in it has to follow that default. Applying an unchanged route does nothing,
/// so the aggregate's own arrival costs nothing.
- (void)listen {
  if (_listening) return;
  _listening = YES;
  AudioObjectPropertySelector selectors[] = {kAudioHardwarePropertyDevices,
                                             kAudioHardwarePropertyDefaultInputDevice,
                                             kAudioHardwarePropertyDefaultOutputDevice};
  for (size_t i = 0; i < sizeof(selectors) / sizeof(selectors[0]); i++) {
    AudioObjectPropertyAddress address = Global(selectors[i]);
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &address, _queue,
                                        ^(UInt32 count, const AudioObjectPropertyAddress* list) {
                                          [self recheckSoon];
                                        });
  }
}

/// One recheck for a burst of changes: a headset arriving reports its input,
/// output and the defaults moving one after another.
- (void)recheckSoon {
  NSUInteger mine = ++_recheck;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), _queue, ^{
    if (mine == self->_recheck) [self apply];
  });
}

- (void)apply {
  NSString* in = Present(_wantedIn, YES);
  NSString* out = Present(_wantedOut, NO);
  if (in == nil && out == nil) {
    [self moveTo:@"default" device:kAudioObjectUnknown made:kAudioObjectUnknown];
    return;
  }
  NSString* inUID = in ?: DefaultUID(YES);
  NSString* outUID = out ?: DefaultUID(NO);
  if (inUID == nil || outUID == nil || [inUID isEqualToString:outUID]) {
    // One device for both, or the only one there is (with no mic at all, the
    // output alone, and nothing to record).
    NSString* one = outUID ?: inUID;
    [self moveTo:[@"device " stringByAppendingString:one]
          device:DeviceForUID(one)
            made:kAudioObjectUnknown];
    return;
  }
  NSString* route = [NSString stringWithFormat:@"aggregate of %@ and %@", inUID, outUID];
  if ([route isEqualToString:_applied]) return;
  AudioObjectID made = [self aggregateOf:inUID and:outUID];
  if (made == kAudioObjectUnknown) {
    SAY(@"no aggregate of %@ and %@; on the defaults", inUID, outUID);
    [self moveTo:@"default" device:kAudioObjectUnknown made:kAudioObjectUnknown];
    return;
  }
  [self moveTo:route device:made made:made];
}

/// Makes [device] (unknown: the engine's own default) the engine's from now
/// on, and has the module build a running engine again, which puts it there
/// (-didCreateEngine, -willEnableEngine). The engine is stopped and the module
/// told as AVAudioEngine tells it when a device changes under it: the module
/// rebuilds a stopped engine on that notice. Moving the running unit instead
/// was refused for a device without a mic while the engine recorded (-10851),
/// which going back to the default needs.
- (void)moveTo:(NSString*)route device:(AudioObjectID)device made:(AudioObjectID)made {
  if ([route isEqualToString:_applied]) {
    if (made != kAudioObjectUnknown) AudioHardwareDestroyAggregateDevice(made);
    return;
  }
  SAY(@"%@", route);
  _applied = route;
  _device = device;
  AVAudioEngine* engine = _engine;
  if (engine != nil && engine.isRunning && !engine.isInManualRenderingMode) {
    [engine stop];
    [[NSNotificationCenter defaultCenter]
        postNotificationName:AVAudioEngineConfigurationChangeNotification
                      object:engine];
  }
  if (_aggregate != kAudioObjectUnknown && _aggregate != made) {
    AudioHardwareDestroyAggregateDevice(_aggregate);
  }
  _aggregate = made;
}

/// A private aggregate of [inUID] and [outUID] on the output's clock, the
/// mic's drift corrected. The engine records from its first input channels
/// and plays to its first output channels, so the output's device comes
/// first, unless it has a mic of its own and the chosen mic plays nothing,
/// when the mic's comes first. With both a mic on the output and outputs on
/// the mic (two headsets), the output wins and the mic is the output's.
- (AudioObjectID)aggregateOf:(NSString*)inUID and:(NSString*)outUID {
  BOOL outHasMic = HasStreams(DeviceForUID(outUID), YES);
  BOOL inPlays = HasStreams(DeviceForUID(inUID), NO);
  BOOL micFirst = outHasMic && !inPlays;
  if (outHasMic && inPlays) {
    SAY(@"%@ has a mic and %@ plays; recording from the output's", outUID, inUID);
  }
  Float64 inRate = RateOf(inUID), outRate = RateOf(outUID);
  if (inRate != outRate) {
    SAY(@"%@ runs at %.0f Hz and %@ at %.0f Hz", inUID, inRate, outUID, outRate);
  }
  NSDictionary* mic = @{
    @kAudioSubDeviceUIDKey : inUID,
    @kAudioSubDeviceDriftCompensationKey : @1,
  };
  NSDictionary* speakers = @{@kAudioSubDeviceUIDKey : outUID};
  NSString* uid = [NSString stringWithFormat:@"%@%d.%lu", kRouteUIDPrefix, getpid(),
                                             (unsigned long)++_made];
  NSDictionary* description = @{
    @kAudioAggregateDeviceNameKey : @"Rift call",
    @kAudioAggregateDeviceUIDKey : uid,
    @kAudioAggregateDeviceIsPrivateKey : @1,
    @kAudioAggregateDeviceIsStackedKey : @0,
    @kAudioAggregateDeviceMainSubDeviceKey : outUID,
    @kAudioAggregateDeviceSubDeviceListKey : micFirst ? @[ mic, speakers ] : @[ speakers, mic ],
  };
  AudioObjectID made = kAudioObjectUnknown;
  OSStatus status =
      AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)description, &made);
  if (status != noErr || made == kAudioObjectUnknown) {
    SAY(@"aggregate refused (%d)", (int)status);
    return kAudioObjectUnknown;
  }
  return made;
}

// ── The module's observer ──────────────────────────────────
//
// Everything goes on to the observer that was there (LiveKit's), which owns
// the engine's life; only a new engine is put on the route first.

- (BOOL)respondsToSelector:(SEL)selector {
  // The module calls only the first "will enable" variant it finds; this
  // answers the newer one and passes it on as the observer takes it.
  if (selector == @selector(audioDeviceModule:willEnableEngine:isPlayoutEnabled:isRecordingEnabled:)) {
    return NO;
  }
  return [super respondsToSelector:selector] || [_inner respondsToSelector:selector];
}

- (id)forwardingTargetForSelector:(SEL)selector {
  return _inner;
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
               didCreateEngine:(AVAudioEngine*)engine {
  __block AudioObjectID device = kAudioObjectUnknown;
  dispatch_sync(_queue, ^{
    self->_engine = engine;
    device = self->_device;
  });
  // On the Mac the engine's input and output share this one unit, so this is
  // the mic's device too. Put there before the module wires its nodes, so
  // they take the device's formats.
  [self put:engine on:device when:@"made"];
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if ([inner respondsToSelector:_cmd]) return [inner audioDeviceModule:module didCreateEngine:engine];
  return 0;
}

/// Puts [engine]'s unit on [device] unless it is there already.
- (void)put:(AVAudioEngine*)engine on:(AudioObjectID)device when:(NSString*)when {
  if (device == kAudioObjectUnknown || engine.isInManualRenderingMode) return;
  AudioUnit unit = engine.outputNode.audioUnit;
  AudioObjectID now = kAudioObjectUnknown;
  UInt32 size = sizeof(now);
  AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                       &now, &size);
  if (now == device) return;
  OSStatus status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                         kAudioUnitScope_Global, 0, &device, sizeof(device));
  SAY(@"engine %@: device %u to %u%@", when, (unsigned)now, (unsigned)device,
      status == noErr ? @"" : [NSString stringWithFormat:@" refused (%d)", (int)status]);
}

/// Again as the engine is enabled, now knowing whether it will record.
/// AVAudioEngine makes its input node the first time it is asked for it, and
/// puts the unit on the aggregate macOS makes of the default mic and speakers
/// as it does; the module first asks in its "enable input" step, reading the
/// device's format there for everything after. So the input node is made
/// here, before that step, and the unit put back on the route, where the
/// module then reads the route's format. Moved any later, after the module had
/// read the format, AVAudioEngine refused to start (its input format invalid).
- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
              willEnableEngine:(AVAudioEngine*)engine
              isPlayoutEnabled:(BOOL)isPlayoutEnabled
            isRecordingEnabled:(BOOL)isRecordingEnabled
      isVoiceProcessingEnabled:(BOOL)isVoiceProcessingEnabled {
  __block AudioObjectID device = kAudioObjectUnknown;
  dispatch_sync(_queue, ^{
    device = self->_device;
  });
  if (device != kAudioObjectUnknown && isRecordingEnabled && !engine.isInManualRenderingMode) {
    (void)engine.inputNode;
  }
  [self put:engine on:device when:@"enabled"];
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  SEL withProcessing = @selector(audioDeviceModule:
                                  willEnableEngine:isPlayoutEnabled:isRecordingEnabled:
                                       isVoiceProcessingEnabled:);
  if ([inner respondsToSelector:withProcessing]) {
    return [inner audioDeviceModule:module
                   willEnableEngine:engine
                   isPlayoutEnabled:isPlayoutEnabled
                 isRecordingEnabled:isRecordingEnabled
           isVoiceProcessingEnabled:isVoiceProcessingEnabled];
  }
  SEL without = @selector(audioDeviceModule:willEnableEngine:isPlayoutEnabled:isRecordingEnabled:);
  if ([inner respondsToSelector:without]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [inner audioDeviceModule:module
                   willEnableEngine:engine
                   isPlayoutEnabled:isPlayoutEnabled
                 isRecordingEnabled:isRecordingEnabled];
#pragma clang diagnostic pop
  }
  return 0;
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
               willStartEngine:(AVAudioEngine*)engine
              isPlayoutEnabled:(BOOL)isPlayoutEnabled
            isRecordingEnabled:(BOOL)isRecordingEnabled {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module
                  willStartEngine:engine
                 isPlayoutEnabled:isPlayoutEnabled
               isRecordingEnabled:isRecordingEnabled];
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
                 didStopEngine:(AVAudioEngine*)engine
              isPlayoutEnabled:(BOOL)isPlayoutEnabled
            isRecordingEnabled:(BOOL)isRecordingEnabled {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module
                    didStopEngine:engine
                 isPlayoutEnabled:isPlayoutEnabled
               isRecordingEnabled:isRecordingEnabled];
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
              didDisableEngine:(AVAudioEngine*)engine
              isPlayoutEnabled:(BOOL)isPlayoutEnabled
            isRecordingEnabled:(BOOL)isRecordingEnabled {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module
                 didDisableEngine:engine
                 isPlayoutEnabled:isPlayoutEnabled
               isRecordingEnabled:isRecordingEnabled];
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
             willReleaseEngine:(AVAudioEngine*)engine {
  dispatch_sync(_queue, ^{
    if (self->_engine == engine) self->_engine = nil;
  });
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module willReleaseEngine:engine];
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
                        engine:(AVAudioEngine*)engine
      configureInputFromSource:(AVAudioNode*)source
                 toDestination:(AVAudioNode*)destination
                    withFormat:(AVAudioFormat*)format
                       context:(NSDictionary*)context {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module
                           engine:engine
         configureInputFromSource:source
                    toDestination:destination
                       withFormat:format
                          context:context];
}

- (NSInteger)audioDeviceModule:(RTCAudioDeviceModule*)module
                        engine:(AVAudioEngine*)engine
     configureOutputFromSource:(AVAudioNode*)source
                 toDestination:(AVAudioNode*)destination
                    withFormat:(AVAudioFormat*)format
                       context:(NSDictionary*)context {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if (![inner respondsToSelector:_cmd]) return 0;
  return [inner audioDeviceModule:module
                           engine:engine
        configureOutputFromSource:source
                    toDestination:destination
                       withFormat:format
                          context:context];
}

- (void)audioDeviceModule:(RTCAudioDeviceModule*)module
    didReceiveSpeechActivityEvent:(RTCSpeechActivityEvent)event {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if ([inner respondsToSelector:_cmd]) {
    [inner audioDeviceModule:module didReceiveSpeechActivityEvent:event];
  }
}

- (void)audioDeviceModuleDidUpdateDevices:(RTCAudioDeviceModule*)module {
  id<RTCAudioDeviceModuleDelegate> inner = _inner;
  if ([inner respondsToSelector:_cmd]) [inner audioDeviceModuleDidUpdateDevices:module];
}

@end
#endif
