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

/// Whether another process holds [uid] for itself (hog mode). Starting a
/// side there fails, but only after AudioDeviceStart has blocked for about
/// 7 s (Dec 6 2026), with that side silent and WebRTC's worker thread held.
static BOOL HeldElsewhere(NSString* _Nullable uid) {
  AudioObjectID device = DeviceForUID(uid);
  if (device == kAudioObjectUnknown) return NO;
  AudioObjectPropertyAddress address = Global(kAudioDevicePropertyHogMode);
  if (!AudioObjectHasProperty(device, &address)) return NO;
  pid_t owner = -1;
  UInt32 size = sizeof(owner);
  if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &owner) != noErr) return NO;
  return owner != -1 && owner != getpid();
}

/// Restarts that a side needs, beyond being where its pick says.
typedef NS_ENUM(NSInteger, RiftSideState) {
  /// Running where the module put it, or stopped by WebRTC.
  RiftSideSettled = 0,
  /// Output only: the route stopped it and could start it again nowhere,
  /// after initialising (1) or starting (2) it.
  RiftSideStrandedInitialised = 1,
  RiftSideStrandedPlaying = 2,
};

@implementation RiftCallRoute {
  dispatch_queue_t _queue;
  RTCAudioDeviceModule* _module;
  NSString* _wantedIn;   // nil: the system default
  NSString* _wantedOut;  // nil: the system default
  RiftSideState _strandedOut;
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
    __weak RiftCallRoute* weakSelf = self;
    AudioObjectPropertyAddress devices = Global(kAudioHardwarePropertyDevices);
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &devices, _queue,
                                        ^(UInt32 count, const AudioObjectPropertyAddress* a) {
                                          [weakSelf devicesChanged];
                                        });
    AudioObjectPropertyAddress defaultIn = Global(kAudioHardwarePropertyDefaultInputDevice);
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &defaultIn, _queue,
                                        ^(UInt32 count, const AudioObjectPropertyAddress* a) {
                                          [weakSelf defaultChanged:YES];
                                        });
    AudioObjectPropertyAddress defaultOut = Global(kAudioHardwarePropertyDefaultOutputDevice);
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &defaultOut, _queue,
                                        ^(UInt32 count, const AudioObjectPropertyAddress* a) {
                                          [weakSelf defaultChanged:NO];
                                        });
  }
  return self;
}

- (void)attach:(RTCAudioDeviceModule*)module {
  dispatch_sync(_queue, ^{
    self->_module = module;
  });
}

- (void)callConnectionMade {
  // Not waited for: WebRTC opens a side only once the connection carries
  // audio, well after this has run, and a side it opened first is moved.
  dispatch_async(_queue, ^{
    self->_strandedOut = RiftSideSettled;
    [self settle:YES defaultMoved:NO];
    [self settle:NO defaultMoved:NO];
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

// ── Moving the call ──────────────────────────────────────────────

/// CoreAudio's devices changed. On the route's queue.
- (void)devicesChanged {
  SAY(@"%@", @"devices changed");
  [self settle:YES defaultMoved:NO];
  [self settle:NO defaultMoved:NO];
}

/// The system's default mic or output changed. On the route's queue.
- (void)defaultChanged:(BOOL)isInput {
  [self settle:isInput defaultMoved:YES];
}

- (void)want:(NSString*)deviceId input:(BOOL)isInput done:(void (^)(NSString*))done {
  dispatch_async(_queue, ^{
    NSString* refusal = [self take:[deviceId isEqualToString:kDefault] ? nil : deviceId
                             input:isInput];
    if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(refusal); });
  });
}

/// Makes [uid] the pick for one side and moves the side there. On the
/// route's queue.
- (NSString* _Nullable)take:(NSString* _Nullable)uid input:(BOOL)isInput {
  if (_module == nil) return @"no call audio yet";
  if ([self entryFor:uid input:isInput] == nil) {
    return [NSString stringWithFormat:@"%@ is not there", uid ?: kDefault];
  }
  if (HeldElsewhere(uid)) return @"another app has it to itself";
  if (isInput) {
    _wantedIn = uid;
  } else {
    _wantedOut = uid;
  }
  if ([self settle:isInput defaultMoved:NO]) return nil;
  // Refused while still there (a format the module cannot take, a device
  // that stopped answering): given up, or every later change would try it again, each
  // try a gap. One that went away meanwhile stays the pick, moved back to
  // when it returns.
  if (uid != nil && [self entryFor:uid input:isInput] != nil) {
    if (isInput) {
      _wantedIn = nil;
    } else {
      _wantedOut = nil;
    }
  }
  return @"the call's audio would not start there";
}

/// Puts one side where it belongs: on its pick while that is there, else on
/// the system default. Only the route moves a side: Rift's WebRTC.framework
/// keeps the module from moving one itself, which it did on CoreAudio's own
/// thread, at the same time as a move here. The module keeps a device as its
/// place in the list, which a device coming or going shifts, so a stopped
/// side is pointed again before WebRTC starts it, and a running one that now
/// reads as elsewhere is restarted. [defaultMoved]: the system default
/// changed, so a side running on the default entry starts again there.
/// Returns NO when the side would not start on its place, and is then on the
/// default, or stopped if that would not start either. On the route's queue.
- (BOOL)settle:(BOOL)isInput defaultMoved:(BOOL)defaultMoved {
  RTCAudioDeviceModule* module = _module;
  if (module == nil) return YES;
  NSString* wanted = isInput ? _wantedIn : _wantedOut;
  RTCIODevice* fallback = [self entryFor:nil input:isInput];
  RTCIODevice* target =
      (HeldElsewhere(wanted) ? nil : [self entryFor:wanted input:isInput]) ?: fallback;
  if (target == nil) return YES;  // no device at all: nothing to run on

  BOOL initialised = isInput ? module.isRecordingInitialized : module.isPlayoutInitialized;
  if (initialised && !isInput) _strandedOut = RiftSideSettled;
  RiftSideState stranded = isInput ? RiftSideSettled : _strandedOut;
  if (!initialised && stranded == RiftSideSettled) {
    // Stopped: WebRTC opens it when it needs it, wherever it is pointed.
    [self point:target input:isInput];
    return YES;
  }

  if (initialised) {
    RTCIODevice* now = isInput ? module.inputDevice : module.outputDevice;
    BOOL there = [now.deviceId isEqualToString:target.deviceId];
    BOOL defaultEntry = [target.deviceId isEqualToString:kDefault];
    if (there && !(defaultMoved && defaultEntry)) return YES;
  }

  BOOL running = initialised ? (isInput ? module.isRecording : module.isPlaying)
                             : stranded == RiftSideStrandedPlaying;
  if (initialised) {
    if (isInput) {
      [module stopRecording];
    } else {
      [module stopPlayout];
    }
  }
  if ([self start:target input:isInput running:running]) {
    if (!isInput) _strandedOut = RiftSideSettled;
    SAY(@"%@ on %@", isInput ? @"mic" : @"output", target.name);
    return YES;
  }
  if (fallback != nil && ![target.deviceId isEqualToString:fallback.deviceId] &&
      [self start:fallback input:isInput running:running]) {
    if (!isInput) _strandedOut = RiftSideSettled;
    SAY(@"%@ would not start on %@, on the default", isInput ? @"mic" : @"output", target.name);
    return NO;
  }
  // Nowhere would take it. The output is tried again at the next change: the
  // module would start it only for a new voice in the call. The mic is not,
  // as a mute meanwhile, which WebRTC cannot tell the route, would have it
  // opened while muted: WebRTC opens it again at the next unmute.
  if (!isInput) {
    _strandedOut = running ? RiftSideStrandedPlaying : RiftSideStrandedInitialised;
  }
  SAY(@"%@ would not start on %@ or the default", isInput ? @"mic" : @"output", target.name);
  return NO;
}

- (void)point:(RTCIODevice*)entry input:(BOOL)isInput {
  if (isInput) {
    _module.inputDevice = entry;
  } else {
    _module.outputDevice = entry;
  }
}

/// Points a stopped side at [entry], initialises it, and starts it if it was
/// [running]. Each side has its own IOProc, even on one device (the patch to
/// WebRTC's module that Rift's WebRTC.framework carries), so the other side
/// plays or records on throughout.
- (BOOL)start:(RTCIODevice*)entry input:(BOOL)isInput running:(BOOL)running {
  RTCAudioDeviceModule* module = _module;
  [self point:entry input:isInput];
  if (isInput) {
    if ([module initRecording] != 0) return NO;
    if (running && [module startRecording] != 0) {
      [module stopRecording];
      return NO;
    }
  } else {
    if ([module initPlayout] != 0) return NO;
    if (running && [module startPlayout] != 0) {
      [module stopPlayout];
      return NO;
    }
  }
  return YES;
}

@end
#endif
