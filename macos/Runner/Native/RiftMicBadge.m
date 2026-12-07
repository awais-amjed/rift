#import "RiftMicBadge.h"

/// The Dock tile while the mic is live: the app's icon, and the badge over
/// its lower right corner.
@interface RiftMicBadgeTile : NSView
@end

@implementation RiftMicBadgeTile

- (void)drawRect:(NSRect)dirtyRect {
  const NSRect bounds = self.bounds;
  [NSApp.applicationIconImage drawInRect:bounds
                                fromRect:NSZeroRect
                               operation:NSCompositingOperationSourceOver
                                fraction:1.0];

  // About the share of the button the Windows overlay takes.
  const CGFloat side = NSWidth(bounds) * 0.42;
  const NSRect circle = NSMakeRect(NSMaxX(bounds) - side, NSMinY(bounds), side, side);
  [[NSColor colorWithSRGBRed:0.19 green:0.78 blue:0.35 alpha:1.0] setFill];
  [[NSBezierPath bezierPathWithOvalInRect:circle] fill];

  NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
      configurationWithPointSize:side * 0.5
                          weight:NSFontWeightBold];
  config = [config configurationByApplyingConfiguration:
                       [NSImageSymbolConfiguration
                           configurationWithHierarchicalColor:
                               [NSColor colorWithWhite:0.08 alpha:1.0]]];
  NSImage *mic = [[NSImage imageWithSystemSymbolName:@"mic.fill"
                            accessibilityDescription:@"Microphone on"]
      imageWithSymbolConfiguration:config];
  if (mic == nil) return;
  const NSSize size = mic.size;
  const NSRect micRect = NSMakeRect(NSMidX(circle) - size.width / 2,
                                    NSMidY(circle) - size.height / 2,
                                    size.width, size.height);
  [mic drawInRect:micRect];
}

@end

@implementation RiftMicBadge {
  BOOL _on;
}

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  RiftMicBadge *instance = [[RiftMicBadge alloc] init];
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/mic_badge"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if (![call.method isEqualToString:@"set"]) {
    result(FlutterMethodNotImplemented);
    return;
  }
  const BOOL on = [call.arguments isKindOfClass:[NSNumber class]] &&
                  [call.arguments boolValue];
  if (on != _on) {
    _on = on;
    NSDockTile *tile = NSApp.dockTile;
    // Without a view of its own the tile is the app's icon again.
    tile.contentView = on ? [[RiftMicBadgeTile alloc]
                                initWithFrame:NSMakeRect(0, 0, tile.size.width,
                                                         tile.size.height)]
                          : nil;
    [tile display];
  }
  result(nil);
}

@end
