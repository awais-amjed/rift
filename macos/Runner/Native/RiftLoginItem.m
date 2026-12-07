#import "RiftLoginItem.h"

#import <ServiceManagement/ServiceManagement.h>

#import "RiftLaunch.h"

#include <crt_externs.h>

// Whether a start at login stays hidden: Dart's "Start minimized".
static NSString *const kStartHiddenKey = @"RiftLoginItemStartsHidden";
// Whether Rift has registered the item before: found missing at a start after
// that, the person took it out in System Settings.
static NSString *const kRegisteredKey = @"RiftLoginItemRegistered";

@implementation RiftLoginItem {
  __weak NSView *_view;
  BOOL _launched;
  BOOL _loginItem;
  BOOL _hidden;
  NSMutableArray<FlutterResult> *_waiting;
}

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  RiftLoginItem *instance = [[RiftLoginItem alloc] init];
  instance->_view = registrar.view;
  instance->_waiting = [NSMutableArray array];
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/login_item"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];

  // Asked at both ends of launching: the open event that says how the app
  // was started is current during one of them.
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  __weak RiftLoginItem *weak = instance;
  __block id willFinish = [center
      addObserverForName:NSApplicationWillFinishLaunchingNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [NSNotificationCenter.defaultCenter removeObserver:willFinish];
                [weak noteLoginItem];
              }];
  __block id didFinish = [center
      addObserverForName:NSApplicationDidFinishLaunchingNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                [NSNotificationCenter.defaultCenter removeObserver:didFinish];
                [weak launched];
              }];
}

/// Whether the event that opened the app says a login item started it.
- (void)noteLoginItem {
  NSAppleEventDescriptor *event =
      NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
  if (event.eventClass == kCoreEventClass &&
      event.eventID == kAEOpenApplication &&
      [event paramDescriptorForKeyword:keyAEPropData].enumCodeValue ==
          keyAELaunchedAsLogInItem) {
    _loginItem = YES;
  }
}

- (void)launched {
  [self noteLoginItem];
  _launched = YES;
  const BOOL minimized = rift_launch_minimized(
      *_NSGetArgc(), (const char *const *)*_NSGetArgv());
  _hidden = minimized ||
            (_loginItem &&
             [NSUserDefaults.standardUserDefaults boolForKey:kStartHiddenKey]);
  if (!_hidden) [_view.window makeKeyAndOrderFront:nil];
  for (FlutterResult result in _waiting) result(@(_hidden));
  [_waiting removeAllObjects];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"startedHidden"]) {
    if (_launched) {
      result(@(_hidden));
    } else {
      [_waiting addObject:result];
    }
  } else if ([call.method isEqualToString:@"set"]) {
    NSDictionary *arguments = call.arguments;
    if (![arguments isKindOfClass:[NSDictionary class]]) {
      result([FlutterError errorWithCode:@"arguments" message:nil details:nil]);
      return;
    }
    [NSUserDefaults.standardUserDefaults
        setBool:[arguments[@"minimized"] boolValue]
         forKey:kStartHiddenKey];
    NSError *error = nil;
    BOOL on = NO;
    if (![self setEnabled:[arguments[@"enabled"] boolValue]
                  atStart:[arguments[@"atStart"] boolValue]
                       on:&on
                    error:&error]) {
      result([FlutterError errorWithCode:@"login_item"
                                 message:error.localizedDescription
                                 details:nil]);
      return;
    }
    result(@(on));
  } else {
    result(FlutterMethodNotImplemented);
  }
}

/// Registers or removes the login item, leaving it alone when it already is
/// as asked: registering again shows the person macOS's notice again. At a
/// start, an item Rift registered before and finds gone was taken out in
/// System Settings, and stays out: put back at every start, the system's own
/// list could not turn Rift off. |on| says whether it is on after.
- (BOOL)setEnabled:(BOOL)enabled
           atStart:(BOOL)atStart
                on:(BOOL *)on
             error:(NSError **)error {
  SMAppService *service = SMAppService.mainAppService;
  const SMAppServiceStatus status = service.status;
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  *on = NO;
  if (enabled) {
    // Waiting for approval in System Settings is the person's to give.
    if (status == SMAppServiceStatusEnabled ||
        status == SMAppServiceStatusRequiresApproval) {
      *on = YES;
      return YES;
    }
    if (atStart && status == SMAppServiceStatusNotRegistered &&
        [defaults boolForKey:kRegisteredKey]) {
      return YES;
    }
    if (![service registerAndReturnError:error]) return NO;
    [defaults setBool:YES forKey:kRegisteredKey];
    *on = YES;
    return YES;
  }
  if (status == SMAppServiceStatusNotRegistered ||
      status == SMAppServiceStatusNotFound) {
    return YES;
  }
  return [service unregisterAndReturnError:error];
}

@end
