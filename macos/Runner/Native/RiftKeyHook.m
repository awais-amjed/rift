#import "RiftKeyHook.h"

// Carbon for the keyboard layout (TIS, UCKeyTranslate). Modules are on in the
// runner (CLANG_ENABLE_MODULES), so these imports link their frameworks too.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/hidsystem/IOLLEvent.h>

#include <pthread.h>

// Rift's log, in the Rust library, which goes in a bug report.
extern void rift_runner_log(const char *line);
#include <stdatomic.h>
#include <time.h>

// ── Codes ───────────────────────────────────────────────────────────────────
//
// Keys go by their Mac key code (kVK_*, under 128); mouse buttons after them,
// by the number macOS gives them. Dart turns either into the code the Windows
// hook would report (lib/logic/ptt/mac_key_codes.dart).

enum { kKeyCodes = 128, kButtons = 32, kCodes = kKeyCodes + kButtons };

static const int kRightButton = kKeyCodes + 1;

static bool IsButton(int code) { return code >= kKeyCodes; }

// ── State ───────────────────────────────────────────────────────────────────
//
// What Dart wants hooked (rift/ptt_hooks `want`): bit 1 the keyboard, bit 2
// the mouse's buttons. Written on the main thread, read on the tap thread.
enum { kWantKeyboard = 1, kWantMouse = 2 };
static atomic_int gWanted = 0;

// The keyboard's repeat delay, read from AppKit on the main thread.
static atomic_uint_fast64_t gRepeatDelayMs = 500;

// The tap thread and its run loop. Everything below them is the tap thread's
// alone: the taps' callback and every timer run on it.
static pthread_t gThread;
static bool gRunning = false;  // main thread
static CFRunLoopRef gLoop = NULL;

static CFMachPortRef gKeyTap = NULL;
static CFRunLoopSourceRef gKeySource = NULL;
static CFMachPortRef gMouseTap = NULL;
static CFRunLoopSourceRef gMouseSource = NULL;

// Whether Input Monitoring is allowed, as last told to Dart: -1 not yet.
static int gAllowed = -1;
// While a hook is wanted, the permission is looked at every few seconds: it
// can be given in System Settings with Rift in the background, or taken away.
// On macOS 27.2 the answer a running Rift reads did not change either way
// until Rift restarted (Dec 2 2026); the look stays for a macOS that tells.
static CFRunLoopTimerRef gAccessTimer = NULL;
static const CFTimeInterval kAccessCheckSeconds = 3;

// The one instance, which owns the sink. Main thread only.
static RiftKeyHook *gHook = nil;

// ── Held-key check ──────────────────────────────────────────────────────────
//
// The Windows hook's check, ported (global_key_hook.cpp says why each rule is
// there). A tap can miss a key-up: macOS keeps every key from the taps while
// secure input is on (a password field, Terminal's Secure Keyboard Entry), and
// takes a tap out for a moment when it is slow. Dart would then go on holding
// the key, the mic open. So while the tap believes a key is down, a timer asks
// macOS whether it still is, and reports the release itself when it is not.
//
// macOS can be wrong the other way, as Windows was. A key another program
// sends rather than the keyboard (a remote desktop, a macro tool) may never be
// down to the system, and believing it played the push-to-talk tones over and
// over on Windows. So, as there: a key still auto-repeating is held whatever
// macOS says; a mouse button, and on the Mac a modifier too, since neither
// repeats, is believed up only once macOS has said it was down during this
// press; and a key macOS has not seen down that another key went down after
// (which ends its repeats) is held until the tap hears it let go, unless the
// check has just found key-ups going missing.
//
// Believing only macOS's "down" kept a modifier tapped for less than the
// check's first 100 ms held for good, when its key-up went missing: the mic
// open until the key was pressed again. So while key-ups are known to be going
// missing, macOS taking the tap out a moment ago or secure input on, a key
// macOS never saw down is let go of all the same.

static uint64_t gDownSince[kCodes];
static uint64_t gLastDown[kCodes];
static uint64_t gRepeatGap[kCodes];
static bool gOsSawDown[kCodes];
static bool gSuperseded[kCodes];
static int gLastKey = -1;
static CFRunLoopTimerRef gHeldTimer = NULL;
// When macOS last took the taps out (NowMs), 0 never: key-ups may have gone
// missing for a while after.
static uint64_t gTapOutAt = 0;
static const uint64_t kTapOutMs = 1000;

// How often a held key is checked, and how long a fresh press is left alone
// first, before macOS's own record has caught up.
static const uint64_t kHeldCheckMs = 100;

static uint64_t NowMs(void) {
  return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000;
}

static bool IsModifier(int code) {
  switch (code) {
    case kVK_Shift: case kVK_RightShift: case kVK_Control:
    case kVK_RightControl: case kVK_Option: case kVK_RightOption:
    case kVK_Command: case kVK_RightCommand: case kVK_CapsLock:
    case kVK_Function:
      return true;
    default:
      return false;
  }
}

// Neither repeats, so a press macOS never saw cannot be told from one that
// ended by its repeats stopping.
static bool Repeats(int code) { return !IsButton(code) && !IsModifier(code); }

static void PostCode(int code, bool down, bool byCheck);

// How long after a key's latest down another is due: the delay before the
// first repeat, then a few repeat gaps, each with room for a busy machine.
static uint64_t RepeatDueWithin(int code) {
  const uint64_t first = atomic_load(&gRepeatDelayMs) + 150;
  const uint64_t gap = gRepeatGap[code];
  if (gap == 0) return first;
  return gap * 3 + 50 < first ? gap * 3 + 50 : first;
}

static void Forget(int code) {
  gDownSince[code] = 0;
  gLastDown[code] = 0;
  gRepeatGap[code] = 0;
  gOsSawDown[code] = false;
  gSuperseded[code] = false;
  if (gLastKey == code) gLastKey = -1;
}

static bool StillRepeating(int code, uint64_t now) {
  const uint64_t last = gLastDown[code];
  return last != 0 && now - last < RepeatDueWithin(code);
}

// Whether macOS has the key or button down. The session's combined state
// counts what other programs post as well as the hardware.
static bool OsHasDown(int code) {
  const CGEventSourceStateID state = kCGEventSourceStateCombinedSessionState;
  if (IsButton(code)) {
    return CGEventSourceButtonState(state, (CGMouseButton)(code - kKeyCodes));
  }
  return CGEventSourceKeyState(state, (CGKeyCode)code);
}

static void StopHeldCheck(void) {
  if (gHeldTimer == NULL) return;
  CFRunLoopTimerInvalidate(gHeldTimer);
  CFRelease(gHeldTimer);
  gHeldTimer = NULL;
}

static void CheckHeldKeys(CFRunLoopTimerRef timer, void *info) {
  (void)timer;
  (void)info;
  const uint64_t now = NowMs();
  // Key-ups going missing: the unseen keys go too.
  const bool losing = (gTapOutAt != 0 && now - gTapOutAt < kTapOutMs) ||
                      IsSecureEventInputEnabled();
  bool anyHeld = false;
  bool releasedByCheck = false;
  for (int code = 0; code < kCodes; ++code) {
    const uint64_t since = gDownSince[code];
    if (since == 0) continue;
    if (now - since < kHeldCheckMs) {
      anyHeld = true;
      continue;
    }
    if (OsHasDown(code)) {
      gOsSawDown[code] = true;
      anyHeld = true;
      continue;
    }
    if ((!Repeats(code) && !gOsSawDown[code] && !losing) ||
        (gSuperseded[code] && !gOsSawDown[code] && !losing) ||
        StillRepeating(code, now)) {
      anyHeld = true;
      continue;
    }
    Forget(code);
    PostCode(code, false, true);
    releasedByCheck = true;
  }
  // Key-ups are going missing, so the keys only the tap's key-up could let
  // go of would never be let go of either.
  if (releasedByCheck) {
    anyHeld = false;
    for (int code = 0; code < kCodes; ++code) {
      if (gDownSince[code] == 0) continue;
      if (gSuperseded[code] && !gOsSawDown[code]) {
        Forget(code);
        PostCode(code, false, true);
        continue;
      }
      anyHeld = true;
    }
  }
  if (!anyHeld) StopHeldCheck();
}

static void StartHeldCheck(void) {
  if (gHeldTimer != NULL) return;
  const CFTimeInterval every = kHeldCheckMs / 1000.0;
  gHeldTimer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + every,
                                    every, 0, 0, CheckHeldKeys, NULL);
  CFRunLoopAddTimer(CFRunLoopGetCurrent(), gHeldTimer, kCFRunLoopCommonModes);
}

// Posts a key or button and keeps the held-key record in step with it.
static void ReportKey(int code, bool down) {
  // The right button, as Windows' main buttons, is passed on unchecked: the
  // system's record of it follows the primary-button setting, the tap's not.
  if (code == kRightButton) {
    PostCode(code, down, false);
    return;
  }
  if (!down) {
    PostCode(code, false, false);
    Forget(code);
    return;
  }
  // Only a new press goes to Dart, not each auto-repeat. A release the check
  // made clears gDownSince, so the next repeat is a new press again.
  if (gDownSince[code] == 0) PostCode(code, true, false);
  const uint64_t now = NowMs();
  if (Repeats(code)) {
    if (gLastDown[code] != 0) gRepeatGap[code] = now - gLastDown[code];
    gLastDown[code] = now;
    if (gLastKey != code && gLastKey >= 0 && gDownSince[gLastKey] != 0) {
      gSuperseded[gLastKey] = true;
    }
    gLastKey = code;
    gSuperseded[code] = false;
  }
  if (gDownSince[code] == 0) gDownSince[code] = now;
  StartHeldCheck();
}

// Lets go of everything held from the keyboard (|keyboard|) or the mouse,
// before that tap comes out: its key-ups would never be heard.
static void ReleaseHeld(bool keyboard) {
  for (int code = 0; code < kCodes; ++code) {
    if (gDownSince[code] == 0 || IsButton(code) == keyboard) continue;
    Forget(code);
    PostCode(code, false, true);
  }
}

// ── Modifiers ───────────────────────────────────────────────────────────────
//
// A modifier has no key-down or key-up, only a change of the flags. Which
// side went down is in the device bits; an event another program made may
// carry only the general flag.

static const CGEventFlags kDeviceBits =
    NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK | NX_DEVICELSHIFTKEYMASK |
    NX_DEVICERSHIFTKEYMASK | NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK |
    NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK;

static void ReportFlags(int code, CGEventFlags flags) {
  CGEventFlags device = 0;
  CGEventFlags general = 0;
  switch (code) {
    case kVK_Shift: device = NX_DEVICELSHIFTKEYMASK; general = kCGEventFlagMaskShift; break;
    case kVK_RightShift: device = NX_DEVICERSHIFTKEYMASK; general = kCGEventFlagMaskShift; break;
    case kVK_Control: device = NX_DEVICELCTLKEYMASK; general = kCGEventFlagMaskControl; break;
    case kVK_RightControl: device = NX_DEVICERCTLKEYMASK; general = kCGEventFlagMaskControl; break;
    case kVK_Option: device = NX_DEVICELALTKEYMASK; general = kCGEventFlagMaskAlternate; break;
    case kVK_RightOption: device = NX_DEVICERALTKEYMASK; general = kCGEventFlagMaskAlternate; break;
    case kVK_Command: device = NX_DEVICELCMDKEYMASK; general = kCGEventFlagMaskCommand; break;
    case kVK_RightCommand: device = NX_DEVICERCMDKEYMASK; general = kCGEventFlagMaskCommand; break;
    case kVK_Function: general = kCGEventFlagMaskSecondaryFn; break;
    case kVK_CapsLock:
      // A lock: each press flips it, and nothing says when the key is let
      // go. Flutter makes it a press and a release at once; so does this.
      ReportKey(code, true);
      ReportKey(code, false);
      return;
    default:
      return;
  }
  // fn has no device bit, so its general flag is all there is.
  const bool down =
      device == 0 ? (flags & general) != 0
                  : (flags & device) != 0 ||
                        ((flags & kDeviceBits) == 0 && (flags & general) != 0);
  ReportKey(code, down);
}

// ── Taps ────────────────────────────────────────────────────────────────────

static CGEventRef TapCallback(CGEventTapProxy proxy, CGEventType type,
                              CGEventRef event, void *info) {
  (void)proxy;
  (void)info;
  switch (type) {
    case kCGEventTapDisabledByTimeout:
    case kCGEventTapDisabledByUserInput:
      // macOS takes a tap out without a word when it is slow to answer, as it
      // can be with a game holding every core; push-to-talk was dead until a
      // restart on Windows when its hook was. Put both back. A key-up missed
      // meanwhile is the held-key check's to find.
      gTapOutAt = NowMs();
      if (gKeyTap != NULL) CGEventTapEnable(gKeyTap, true);
      if (gMouseTap != NULL) CGEventTapEnable(gMouseTap, true);
      break;
    case kCGEventKeyDown:
    case kCGEventKeyUp: {
      const int64_t code =
          CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
      if (code >= 0 && code < kKeyCodes) {
        ReportKey((int)code, type == kCGEventKeyDown);
      }
      break;
    }
    case kCGEventFlagsChanged: {
      const int64_t code =
          CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
      if (code >= 0 && code < kKeyCodes) {
        ReportFlags((int)code, CGEventGetFlags(event));
      }
      break;
    }
    case kCGEventRightMouseDown:
    case kCGEventRightMouseUp:
    case kCGEventOtherMouseDown:
    case kCGEventOtherMouseUp: {
      const int64_t button =
          CGEventGetIntegerValueField(event, kCGMouseEventButtonNumber);
      if (button >= 1 && button < kButtons) {
        ReportKey(kKeyCodes + (int)button,
                  type == kCGEventRightMouseDown ||
                      type == kCGEventOtherMouseDown);
      }
      break;
    }
    default:
      break;
  }
  // Listen-only: the event goes on as it came, whatever is returned.
  return event;
}

static void MakeTap(CGEventMask mask, CFMachPortRef *tap,
                    CFRunLoopSourceRef *source) {
  // At the head, so a key another program's tap swallows is still heard, as
  // the Windows hook, installed last, is called first.
  *tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                          kCGEventTapOptionListenOnly, mask, TapCallback, NULL);
  // Said once a change, in the app's log: the access check tries again every
  // few seconds, and a bug report about dead push-to-talk needs the line.
  static bool refused = false;
  if (*tap == NULL) {
    if (!refused) rift_runner_log("key hook: macOS gave no event tap");
    refused = true;
    return;
  }
  if (refused) rift_runner_log("key hook: macOS gave an event tap");
  refused = false;
  *source = CFMachPortCreateRunLoopSource(NULL, *tap, 0);
  CFRunLoopAddSource(CFRunLoopGetCurrent(), *source, kCFRunLoopCommonModes);
  CGEventTapEnable(*tap, true);
}

static void RemoveTap(CFMachPortRef *tap, CFRunLoopSourceRef *source) {
  if (*tap == NULL) return;
  CGEventTapEnable(*tap, false);
  if (*source != NULL) {
    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), *source,
                          kCFRunLoopCommonModes);
    CFRelease(*source);
    *source = NULL;
  }
  CFMachPortInvalidate(*tap);
  CFRelease(*tap);
  *tap = NULL;
}

static void PostAccess(bool allowed);
static void ApplyWanted(void);

static void CheckAccess(CFRunLoopTimerRef timer, void *info) {
  (void)timer;
  (void)info;
  ApplyWanted();
}

// Puts in and takes out the taps to match what Dart wants and what the user
// has allowed. On the tap thread, whose run loop the taps are on.
static void ApplyWanted(void) {
  const int wanted = atomic_load(&gWanted);
  const bool allowed = CGPreflightListenEventAccess();
  if ((int)allowed != gAllowed) {
    gAllowed = allowed;
    PostAccess(allowed);
  }
  const bool keyboard = allowed && (wanted & kWantKeyboard) != 0;
  const bool mouse = allowed && (wanted & kWantMouse) != 0;
  if (keyboard && gKeyTap == NULL) {
    MakeTap(CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) |
                CGEventMaskBit(kCGEventFlagsChanged),
            &gKeyTap, &gKeySource);
  } else if (!keyboard && gKeyTap != NULL) {
    ReleaseHeld(true);
    RemoveTap(&gKeyTap, &gKeySource);
  }
  // Buttons only: no pointer move ever reaches the tap. The left button is
  // never push-to-talk, so it is left out too.
  if (mouse && gMouseTap == NULL) {
    MakeTap(CGEventMaskBit(kCGEventRightMouseDown) |
                CGEventMaskBit(kCGEventRightMouseUp) |
                CGEventMaskBit(kCGEventOtherMouseDown) |
                CGEventMaskBit(kCGEventOtherMouseUp),
            &gMouseTap, &gMouseSource);
  } else if (!mouse && gMouseTap != NULL) {
    ReleaseHeld(false);
    RemoveTap(&gMouseTap, &gMouseSource);
  }
  if (wanted != 0 && gAccessTimer == NULL) {
    gAccessTimer = CFRunLoopTimerCreate(
        NULL, CFAbsoluteTimeGetCurrent() + kAccessCheckSeconds,
        kAccessCheckSeconds, 0, 0, CheckAccess, NULL);
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), gAccessTimer,
                      kCFRunLoopCommonModes);
  } else if (wanted == 0 && gAccessTimer != NULL) {
    CFRunLoopTimerInvalidate(gAccessTimer);
    CFRelease(gAccessTimer);
    gAccessTimer = NULL;
  }
}

static void NothingToDo(CFRunLoopTimerRef timer, void *info) {
  (void)timer;
  (void)info;
}

static void *TapThread(void *ready) {
  pthread_setname_np("rift key hook");
  // macOS waits on no listen-only tap, but a slow one hears keys late, and
  // push-to-talk late is the first word cut.
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
  gLoop = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent());
  // A run loop with nothing in it returns at once.
  CFRunLoopTimerRef keepAlive = CFRunLoopTimerCreate(
      NULL, CFAbsoluteTimeGetCurrent() + 1e10, 0, 0, 0, NothingToDo, NULL);
  CFRunLoopAddTimer(gLoop, keepAlive, kCFRunLoopCommonModes);
  ApplyWanted();
  dispatch_semaphore_signal((__bridge dispatch_semaphore_t)ready);

  CFRunLoopRun();

  RemoveTap(&gKeyTap, &gKeySource);
  RemoveTap(&gMouseTap, &gMouseSource);
  StopHeldCheck();
  if (gAccessTimer != NULL) {
    CFRunLoopTimerInvalidate(gAccessTimer);
    CFRelease(gAccessTimer);
    gAccessTimer = NULL;
  }
  CFRunLoopTimerInvalidate(keepAlive);
  CFRelease(keepAlive);
  for (int code = 0; code < kCodes; ++code) Forget(code);
  gLastKey = -1;
  gAllowed = -1;
  CFRelease(gLoop);
  gLoop = NULL;
  return NULL;
}

// Runs |block| on the tap thread, if it is running. Main thread.
static void OnTapThread(void (^block)(void)) {
  if (!gRunning || gLoop == NULL) return;
  CFRunLoopPerformBlock(gLoop, kCFRunLoopCommonModes, block);
  CFRunLoopWakeUp(gLoop);
}

static void Start(void) {
  if (gRunning) return;
  dispatch_semaphore_t ready = dispatch_semaphore_create(0);
  if (pthread_create(&gThread, NULL, TapThread, (__bridge void *)ready) != 0) {
    rift_runner_log("key hook: no thread for the taps");
    return;
  }
  dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
  gRunning = true;
}

static void Stop(void) {
  if (!gRunning) return;
  OnTapThread(^{
    CFRunLoopStop(CFRunLoopGetCurrent());
  });
  pthread_join(gThread, NULL);
  gRunning = false;
}

// ── Keyboard layout ─────────────────────────────────────────────────────────
//
// What a key types plain and with Shift, for Dart to name the key as Flutter
// does from the layout (FlutterKeyboardLayout.mm). Main thread: the TIS calls
// want it.

static CFDataRef gLayout = NULL;

static void LayoutChanged(CFNotificationCenterRef center, void *observer,
                          CFNotificationName name, const void *object,
                          CFDictionaryRef userInfo) {
  (void)center;
  (void)observer;
  (void)name;
  (void)object;
  (void)userInfo;
  if (gLayout != NULL) CFRelease(gLayout);
  gLayout = NULL;
}

static CFDataRef CurrentLayout(void) {
  if (gLayout != NULL) return gLayout;
  TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
  CFDataRef data = source == NULL ? NULL
                                  : (CFDataRef)TISGetInputSourceProperty(
                                        source, kTISPropertyUnicodeKeyLayoutData);
  if (data == NULL) {
    // An input method (Japanese, say) has no layout data of its own; the
    // keyboard layout beneath it does.
    if (source != NULL) CFRelease(source);
    source = TISCopyCurrentKeyboardLayoutInputSource();
    data = source == NULL ? NULL
                          : (CFDataRef)TISGetInputSourceProperty(
                                source, kTISPropertyUnicodeKeyLayoutData);
  }
  if (data != NULL) gLayout = (CFDataRef)CFRetain(data);
  if (source != NULL) CFRelease(source);
  return gLayout;
}

static bool IsControl(UniChar c) { return c < 0x20 || (c >= 0x7f && c <= 0x9f); }

// The character |keyCode| types, 0 for none; a dead key is pressed twice
// to get its character, and |dead| says so.
static UniChar Clue(UInt16 keyCode, bool shift, bool *dead) {
  *dead = false;
  CFDataRef data = CurrentLayout();
  if (data == NULL) return 0;
  const UCKeyboardLayout *layout =
      (const UCKeyboardLayout *)CFDataGetBytePtr(data);
  const UInt32 modifiers = ((shift ? shiftKey : 0) >> 8) & 0xFF;
  UInt32 deadState = 0;
  UniCharCount length = 0;
  UniChar c = 0;
  OSStatus status = UCKeyTranslate(layout, keyCode, kUCKeyActionDown,
                                   modifiers, LMGetKbdLast(),
                                   kUCKeyTranslateNoDeadKeysBit, &deadState, 1,
                                   &length, &c);
  if (status == noErr && length == 0 && deadState != 0) {
    *dead = true;
    status = UCKeyTranslate(layout, keyCode, kUCKeyActionDown, modifiers,
                            LMGetKbdLast(), kUCKeyTranslateNoDeadKeysBit,
                            &deadState, 1, &length, &c);
  }
  if (status != noErr || length != 1 || IsControl(c)) {
    *dead = false;
    return 0;
  }
  return c;
}

// ── Plugin ──────────────────────────────────────────────────────────────────

@implementation RiftKeyHook {
  FlutterEventSink _sink;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  RiftKeyHook *hook = [[RiftKeyHook alloc] init];
  gHook = hook;
  FlutterEventChannel *keys =
      [FlutterEventChannel eventChannelWithName:@"rift/ptt_keys"
                                binaryMessenger:registrar.messenger];
  [keys setStreamHandler:hook];
  FlutterMethodChannel *hooks =
      [FlutterMethodChannel methodChannelWithName:@"rift/ptt_hooks"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:hook channel:hooks];
  CFNotificationCenterAddObserver(
      CFNotificationCenterGetDistributedCenter(), (__bridge void *)hook,
      LayoutChanged, kTISNotifySelectedKeyboardInputSourceChanged, NULL,
      CFNotificationSuspensionBehaviorDeliverImmediately);
}

- (void)send:(NSDictionary *)event {
  if (_sink != nil) _sink(event);
}

- (void)sendCode:(int)code down:(bool)down byCheck:(bool)byCheck {
  if (_sink == nil) return;
  if (IsButton(code)) {
    [self send:@{
      @"button" : @(code - kKeyCodes),
      @"is_down" : @(down),
      @"by_check" : @(byCheck),
    }];
    return;
  }
  bool plainDead = false;
  bool shiftedDead = false;
  const UniChar plain = Clue((UInt16)code, false, &plainDead);
  const UniChar shifted = Clue((UInt16)code, true, &shiftedDead);
  [self send:@{
    @"key_code" : @(code),
    @"plain" : @(plain),
    @"shifted" : @(shifted),
    @"dead" : @((plainDead ? 1 : 0) | (shiftedDead ? 2 : 0)),
    @"is_down" : @(down),
    @"by_check" : @(byCheck),
  }];
}

- (FlutterError *_Nullable)onListenWithArguments:(id _Nullable)arguments
                                       eventSink:(FlutterEventSink)events {
  _sink = events;
  // The taps go in once Dart says which it wants (rift/ptt_hooks `want`).
  Start();
  return nil;
}

- (FlutterError *_Nullable)onCancelWithArguments:(id _Nullable)arguments {
  Stop();
  _sink = nil;
  return nil;
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"want"]) {
    NSDictionary *args =
        [call.arguments isKindOfClass:[NSDictionary class]] ? call.arguments : @{};
    const bool keyboard = [args[@"keyboard"] isEqual:@YES];
    const bool mouse = [args[@"mouse"] isEqual:@YES];
    atomic_store(&gWanted,
                 (keyboard ? kWantKeyboard : 0) | (mouse ? kWantMouse : 0));
    atomic_store(&gRepeatDelayMs,
                 (uint_fast64_t)(NSEvent.keyRepeatDelay * 1000));
    // Not running yet: the thread reads it when it starts.
    OnTapThread(^{
      ApplyWanted();
    });
    result(nil);
  } else if ([call.method isEqualToString:@"access"]) {
    result(@(CGPreflightListenEventAccess()));
  } else if ([call.method isEqualToString:@"askAccess"]) {
    // macOS shows its prompt once in the app's life; after that this only
    // answers. A yes reaches the taps through the access check.
    result(@(CGRequestListenEventAccess()));
  } else if ([call.method isEqualToString:@"openAccessSettings"]) {
    NSURL *pane = [NSURL
        URLWithString:@"x-apple.systempreferences:com.apple.preference."
                      @"security?Privacy_ListenEvent"];
    [[NSWorkspace sharedWorkspace] openURL:pane];
    result(nil);
  } else {
    result(FlutterMethodNotImplemented);
  }
}

@end

// ── To Dart ─────────────────────────────────────────────────────────────────

static void PostCode(int code, bool down, bool byCheck) {
  dispatch_async(dispatch_get_main_queue(), ^{
    [gHook sendCode:code down:down byCheck:byCheck];
  });
}

static void PostAccess(bool allowed) {
  dispatch_async(dispatch_get_main_queue(), ^{
    [gHook send:@{@"access" : @(allowed)}];
  });
}
