#import "RiftWindowSeen.h"

@implementation RiftWindowSeen {
  __weak NSView *_view;
  FlutterEventSink _sink;
  NSMutableArray<id> *_observers;
  BOOL _reported;
  BOOL _seen;
}

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  RiftWindowSeen *instance = [[RiftWindowSeen alloc] init];
  instance->_view = registrar.view;
  FlutterEventChannel *channel =
      [FlutterEventChannel eventChannelWithName:@"rift/window_seen"
                                binaryMessenger:registrar.messenger];
  // The channel keeps its handler for the engine's life.
  [channel setStreamHandler:instance];
}

- (nullable FlutterError *)onListenWithArguments:(nullable id)arguments
                                       eventSink:(FlutterEventSink)events {
  _sink = events;
  _reported = NO;
  [self watch];
  [self tell];
  return nil;
}

- (nullable FlutterError *)onCancelWithArguments:(nullable id)arguments {
  [self stopWatching];
  _sink = nil;
  return nil;
}

// The occlusion state covers each way Rift goes out of sight; the others are
// heard too, since a window ordered out or minimised says so before its
// occlusion changes, and the answer is the same either way. Each is read a
// turn later: a window about to close is still visible while it says so.
- (void)watch {
  [self stopWatching];
  NSWindow *window = _view.window;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  _observers = [NSMutableArray array];
  __weak RiftWindowSeen *weakSelf = self;
  void (^changed)(NSNotification *) = ^(NSNotification *note) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [weakSelf tell];
    });
  };
  for (NSNotificationName name in @[
         NSWindowDidChangeOcclusionStateNotification,
         NSWindowDidMiniaturizeNotification,
         NSWindowDidDeminiaturizeNotification,
         NSWindowWillCloseNotification,
       ]) {
    [_observers addObject:[center addObserverForName:name
                                              object:window
                                               queue:NSOperationQueue.mainQueue
                                          usingBlock:changed]];
  }
  for (NSNotificationName name in @[
         NSApplicationDidHideNotification,
         NSApplicationDidUnhideNotification,
       ]) {
    [_observers addObject:[center addObserverForName:name
                                              object:NSApp
                                               queue:NSOperationQueue.mainQueue
                                          usingBlock:changed]];
  }
}

- (void)stopWatching {
  for (id observer in _observers) {
    [NSNotificationCenter.defaultCenter removeObserver:observer];
  }
  _observers = nil;
}

- (BOOL)seenNow {
  NSWindow *window = _view.window;
  // No window yet: nothing is known to be hidden.
  if (window == nil) return YES;
  return window.isVisible && !window.isMiniaturized && !NSApp.isHidden &&
         (window.occlusionState & NSWindowOcclusionStateVisible) != 0;
}

- (void)tell {
  if (_sink == nil) return;
  const BOOL seen = [self seenNow];
  if (_reported && seen == _seen) return;
  _reported = YES;
  _seen = seen;
  _sink(@(seen));
}

@end
