#import "RiftRelaunch.h"

#include <fcntl.h>
#include <spawn.h>
#include <unistd.h>

#include <crt_externs.h>

// Waits for the pid in $1 to go, at most 30 s, then runs the rest of its
// arguments: a copy that never quits is still asked to come forward, which
// the single-instance check turns into this one showing itself.
static const char *const kWaitThenOpen =
    "pid=$1; shift; n=0; "
    "while kill -0 \"$pid\" 2>/dev/null && [ $n -lt 150 ]; do sleep 0.2; n=$((n+1)); done; "
    "exec \"$@\"";

/// The new copy's command: `open` on this bundle, with the environment's
/// RIFT_ settings (a test profile) passed on, since Launch Services starts an
/// app in its own environment and not the caller's.
static NSArray<NSString *> *OpenCommand(void) {
  NSMutableArray<NSString *> *command = [NSMutableArray arrayWithObject:@"/usr/bin/open"];
  NSDictionary<NSString *, NSString *> *env = NSProcessInfo.processInfo.environment;
  for (NSString *name in [env.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if (![name hasPrefix:@"RIFT_"]) continue;
    [command addObject:@"--env"];
    [command addObject:[NSString stringWithFormat:@"%@=%@", name, env[name]]];
  }
  [command addObject:NSBundle.mainBundle.bundlePath];
  return command;
}

/// Starts the helper in a session of its own, holding none of Rift's files
/// (the single-instance lock among them), so it outlives this copy.
static BOOL StartHelper(void) {
  NSMutableArray<NSString *> *args = [NSMutableArray
      arrayWithObjects:@"/bin/sh", @"-c", @(kWaitThenOpen), @"rift-relaunch",
                       [NSString stringWithFormat:@"%d", getpid()], nil];
  [args addObjectsFromArray:OpenCommand()];

  NSUInteger count = args.count;
  char **argv = calloc(count + 1, sizeof(char *));
  if (!argv) return NO;
  for (NSUInteger i = 0; i < count; i++) argv[i] = (char *)args[i].UTF8String;

  posix_spawnattr_t attr;
  posix_spawn_file_actions_t files;
  posix_spawnattr_init(&attr);
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT);
  posix_spawn_file_actions_init(&files);
  posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&files, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&files, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
  pid_t helper = 0;
  int failed = posix_spawn(&helper, "/bin/sh", &files, &attr, argv, *_NSGetEnviron());
  posix_spawn_file_actions_destroy(&files);
  posix_spawnattr_destroy(&attr);
  free(argv);
  if (failed != 0) {
    NSLog(@"Rift: the relaunch helper did not start (%d)", failed);
    return NO;
  }
  return YES;
}

@implementation RiftRelaunch

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/relaunch"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:[[RiftRelaunch alloc] init] channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"relaunch"]) {
    result(@(StartHelper()));
  } else {
    result(FlutterMethodNotImplemented);
  }
}

@end
