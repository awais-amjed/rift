// RIFT PATCH 8: the call's mic and speakers on the Mac.
// See RIFT_PATCHES.md and RiftCallRoute.h.
#import "RiftCallRoute.h"

#if TARGET_OS_OSX
#import <CoreAudio/CoreAudio.h>
#import <os/log.h>

#define SAY(...) \
  os_log(OS_LOG_DEFAULT, "Rift call route: %{public}@", [NSString stringWithFormat:__VA_ARGS__])

static NSString* const kDefault = @"default";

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

@implementation RiftCallRoute {
  dispatch_queue_t _queue;
  RTCAudioDeviceModule* _module;
  NSString* _wantedIn;   // nil: the system default
  NSString* _wantedOut;  // nil: the system default
}

+ (instancetype)shared {
  static RiftCallRoute* shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[RiftCallRoute alloc] init];
  });
  return shared;
}

- (instancetype)init {
  if (self = [super init]) {
    _queue = dispatch_queue_create("com.codingfries.rift.call-route", DISPATCH_QUEUE_SERIAL);
    AudioObjectPropertyAddress devices = Global(kAudioHardwarePropertyDevices);
    __weak RiftCallRoute* weakSelf = self;
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &devices, _queue,
                                        ^(UInt32 count, const AudioObjectPropertyAddress* a) {
                                          [weakSelf devicesChanged];
                                        });
  }
  return self;
}

- (void)attach:(RTCAudioDeviceModule*)module {
  dispatch_sync(_queue, ^{
    self->_module = module;
    [self pointStoppedSides];
  });
}

// ── Devices ──────────────────────────────────────────────

/// The module's own id for its entry: "default" stays, a numeric one is
/// CoreAudio's id, given as its UID.
static NSString* _Nullable PublicId(NSString* moduleId) {
  if ([moduleId isEqualToString:kDefault]) return kDefault;
  return UIDOf((AudioObjectID)moduleId.longLongValue);
}

- (NSArray<NSDictionary*>*)devices:(BOOL)input {
  RTCAudioDeviceModule* module = _module;
  NSMutableArray* found = [NSMutableArray array];
  for (RTCIODevice* device in input ? module.inputDevices : module.outputDevices) {
    NSString* uid = PublicId(device.deviceId);
    if (uid == nil) continue;
    [found addObject:@{@"deviceId" : uid, @"label" : device.name}];
  }
  return found;
}

/// The module's entry for [uid] (nil: the default), or nil while it is not
/// there.
- (RTCIODevice* _Nullable)entryFor:(NSString* _Nullable)uid input:(BOOL)input {
  NSArray<RTCIODevice*>* listed = input ? _module.inputDevices : _module.outputDevices;
  NSString* moduleId = kDefault;
  if (uid != nil) {
    AudioObjectID device = DeviceForUID(uid);
    if (device == kAudioObjectUnknown) return nil;
    moduleId = [NSString stringWithFormat:@"%u", (unsigned)device];
  }
  for (RTCIODevice* entry in listed) {
    if ([entry.deviceId isEqualToString:moduleId]) return entry;
  }
  return nil;
}

/// Points each stopped side at its pick, or the default while the pick is
/// gone. On the route's queue.
- (void)pointStoppedSides {
  RTCAudioDeviceModule* module = _module;
  if (module == nil) return;
  if (!module.isRecordingInitialized) {
    module.inputDevice = [self entryFor:_wantedIn input:YES] ?: [self entryFor:nil input:YES];
  }
  if (!module.isPlayoutInitialized) {
    module.outputDevice = [self entryFor:_wantedOut input:NO] ?: [self entryFor:nil input:NO];
  }
}

/// CoreAudio's devices changed. The module keeps a device as its place in
/// the list, which a device coming or going shifts, so a stopped side is
/// pointed at its pick again before WebRTC starts it. A running side whose
/// device went the module moves to the default itself; once the pick is back
/// it is moved onto it again. On the route's queue.
- (void)devicesChanged {
  [self pointStoppedSides];
  if (_wantedIn != nil && [self entryFor:_wantedIn input:YES] != nil) {
    [self moveTo:_wantedIn input:YES];
  }
  if (_wantedOut != nil && [self entryFor:_wantedOut input:NO] != nil) {
    [self moveTo:_wantedOut input:NO];
  }
}

- (void)want:(NSString*)deviceId input:(BOOL)isInput done:(void (^)(NSString*))done {
  dispatch_async(_queue, ^{
    NSString* uid = [deviceId isEqualToString:kDefault] ? nil : deviceId;
    NSString* refusal = [self moveTo:uid input:isInput];
    if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(refusal); });
  });
}

/// Puts one side on [uid], restarting it if it runs. Each side has its own
/// IOProc, even on one device (the patch to WebRTC's module that Rift's
/// WebRTC.framework carries), so the other side plays or records on. On the
/// route's queue.
- (NSString* _Nullable)moveTo:(NSString* _Nullable)uid input:(BOOL)isInput {
  RTCAudioDeviceModule* module = _module;
  if (module == nil) return @"no call audio yet";
  RTCIODevice* entry = [self entryFor:uid input:isInput];
  if (entry == nil) return [NSString stringWithFormat:@"%@ is not there", uid ?: kDefault];
  if (isInput) {
    _wantedIn = uid;
  } else {
    _wantedOut = uid;
  }
  RTCIODevice* now = isInput ? module.inputDevice : module.outputDevice;
  BOOL set = isInput ? module.isRecordingInitialized : module.isPlayoutInitialized;
  if ([now.deviceId isEqualToString:entry.deviceId] || !set) {
    [self pointStoppedSides];
    return nil;
  }
  NSInteger failed = 0;
  if (isInput) {
    BOOL recording = module.isRecording;
    [module stopRecording];
    [self pointStoppedSides];
    failed |= [module initRecording];
    if (recording) failed |= [module startRecording];
  } else {
    BOOL playing = module.isPlaying;
    [module stopPlayout];
    [self pointStoppedSides];
    failed |= [module initPlayout];
    if (playing) failed |= [module startPlayout];
  }
  SAY(@"%@ on %@%@", isInput ? @"mic" : @"output", entry.name, failed ? @", restart failed" : @"");
  return failed ? @"the call's audio would not start again there" : nil;
}

@end
#endif
