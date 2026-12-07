#import "RiftMicAccess.h"

#import <AVFoundation/AVFoundation.h>

@implementation RiftMicAccess

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  RiftMicAccess *instance = [[RiftMicAccess alloc] init];
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/mic_access"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];
}

/// `request`: true once the mic may be used, false if it may not. Asks only
/// when nobody has answered yet; macOS shows its prompt once per app.
- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if (![call.method isEqualToString:@"request"]) {
    result(FlutterMethodNotImplemented);
    return;
  }
  const AVAuthorizationStatus status =
      [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
  if (status != AVAuthorizationStatusNotDetermined) {
    // A comparison is an int in C, and boxed as one Dart reads an int, not a
    // bool: the answer must be boxed as a BOOL.
    result([NSNumber numberWithBool:status == AVAuthorizationStatusAuthorized]);
    return;
  }
  [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                           completionHandler:^(BOOL granted) {
                             dispatch_async(dispatch_get_main_queue(), ^{
                               result([NSNumber numberWithBool:granted]);
                             });
                           }];
}

@end
