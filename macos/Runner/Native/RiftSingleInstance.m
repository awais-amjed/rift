#import "RiftSingleInstance.h"

#import "RiftLaunch.h"
#import "RiftNative.h"

#include <crt_externs.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// Rift's log, in the Rust library; lines before it starts are dropped.
extern void rift_runner_log(const char *line);

// How long a start waits for a copy on its way out (TrayService.quit gives its
// work three seconds, then the app ends) before it gives up.
static const NSTimeInterval kWaitForQuit = 15;
static const useconds_t kRetry = 100 * 1000;

// The running copy's listener, its lock, and whether it is quitting. Only the
// copy holding the lock may take the socket's name: two copies started
// together could otherwise both find nobody listening, and the second unlink
// the first's socket.
static int listen_fd = -1;
static int lock_fd = -1;
static BOOL quitting = NO;
static dispatch_source_t listener = nil;
static __weak NSView *flutter_view = nil;

typedef NS_ENUM(NSInteger, RiftHandOver) {
  RiftHandedOver,
  // On its way out, or not answering yet: ask again.
  RiftWait,
  // Nothing listens there.
  RiftNobody,
};

static int Argc(void) { return *_NSGetArgc(); }
static const char *const *Argv(void) {
  return (const char *const *)*_NSGetArgv();
}

// Where the socket and its lock live: the app's own folder. macOS clears the
// temporary folder of files untouched for three days, and a copy left running
// that long lost both, so a later start took a new lock and ran beside it on
// the same profile.
static NSString *SocketFolder(NSString *bundle) {
  NSString *support = NSSearchPathForDirectoriesInDomains(
                          NSApplicationSupportDirectory, NSUserDomainMask, YES)
                          .firstObject;
  if (support != nil) {
    NSString *folder = [support stringByAppendingPathComponent:bundle];
    if ([NSFileManager.defaultManager createDirectoryAtPath:folder
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:nil]) {
      return folder;
    }
  }
  return NSTemporaryDirectory();
}

static BOOL SocketAddress(struct sockaddr_un *address) {
  memset(address, 0, sizeof *address);
  address->sun_family = AF_UNIX;
#if DEBUG
  const int debug = 1;
#else
  const int debug = 0;
#endif
  const char *profile =
      rift_launch_profile(Argc(), Argv(), getenv("RIFT_PROFILE"), debug);
  NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: @"com.codingfries.rift";
  return rift_launch_socket_path(address->sun_path, sizeof address->sun_path,
                                 SocketFolder(bundle).fileSystemRepresentation,
                                 bundle.UTF8String, profile) == 0;
}

// Lets the copy that answered come forward: macOS 14 passes the focus between
// apps only when the one that has it yields.
static void LetForward(int fd) {
  pid_t pid = 0;
  socklen_t length = sizeof pid;
  if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) != 0 || pid <= 0) {
    return;
  }
  NSRunningApplication *other =
      [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (other == nil) return;
  [NSApp yieldActivationToApplication:other];
  [other activateWithOptions:NSApplicationActivateAllWindows];
}

static RiftHandOver HandOver(const struct sockaddr_un *address, BOOL minimized,
                             const char *link) {
  const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return RiftNobody;
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  // The answer is waited for as long as this start waits at all: given up on
  // sooner, each try left a request queued, and a copy busy for seconds then
  // acted on every one of them, a link once per try.
  const struct timeval timeout = {.tv_sec = (time_t)kWaitForQuit, .tv_usec = 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
  const int nosigpipe = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof nosigpipe);
  if (connect(fd, (const struct sockaddr *)address, sizeof *address) != 0) {
    // Refused or no file is nobody. On macOS a full backlog is refused too,
    // and the lock, which that copy holds, keeps this one waiting.
    const RiftHandOver answer =
        errno == ECONNREFUSED || errno == ENOENT ? RiftNobody : RiftWait;
    close(fd);
    return answer;
  }
  char request[RIFT_LAUNCH_REQUEST_MAX];
  const size_t length =
      rift_launch_request(request, sizeof request, minimized, link);
  if (write(fd, request, length) != (ssize_t)length) {
    close(fd);
    return RiftWait;
  }
  // The end of the request, which the running copy reads up to.
  shutdown(fd, SHUT_WR);
  char answer = 0;
  const ssize_t read_length = read(fd, &answer, 1);
  const BOOL done = read_length == 1 && answer == RIFT_LAUNCH_DONE;
  if (done && !minimized) LetForward(fd);
  close(fd);
  return done ? RiftHandedOver : RiftWait;
}

static BOOL TakeLock(const struct sockaddr_un *address) {
  if (lock_fd >= 0) return YES;
  char path[sizeof address->sun_path + 8];
  snprintf(path, sizeof path, "%s.lock", address->sun_path);
  const int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  // No lock to be had: on as without one.
  if (fd < 0) return YES;
  if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
    close(fd);
    return NO;
  }
  lock_fd = fd;
  return YES;
}

/// Hands `url` to the app as macOS hands it a link, which app_links passes to
/// Dart (InviteLinkListener).
static void OpenLink(NSString *link) {
  NSURL *url = [NSURL URLWithString:link];
  id<NSApplicationDelegate> delegate = NSApp.delegate;
  if (url == nil || ![delegate respondsToSelector:@selector(application:openURLs:)]) {
    rift_runner_log("single instance: a link could not be passed on");
    return;
  }
  [delegate application:NSApp openURLs:@[ url ]];
}

static void Show(void) {
  NSWindow *window = flutter_view.window;
  if (window == nil) return;
  [NSApp unhide:nil];
  if (window.isMiniaturized) [window deminiaturize:nil];
  [window makeKeyAndOrderFront:nil];
  [NSApp activate];
}

static void OnLaunch(void) {
  const int fd = accept(listen_fd, NULL, NULL);
  if (fd < 0) return;
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  // On macOS an accepted socket inherits the listener's O_NONBLOCK, and a
  // read before the start's write landed then found nothing and answered
  // done: the window stayed hidden and the link was lost. Blocking, the
  // timeout below is what bounds the read.
  fcntl(fd, F_SETFL, 0);
  // The start writes its request and ends it at once; one that does not is
  // given up on rather than left holding the main thread.
  const struct timeval timeout = {.tv_sec = 1, .tv_usec = 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
  const int nosigpipe = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof nosigpipe);
  char request[RIFT_LAUNCH_REQUEST_MAX];
  size_t length = 0;
  while (length < sizeof request) {
    const ssize_t n = read(fd, request + length, sizeof request - length);
    if (n <= 0) break;
    length += (size_t)n;
  }
  // Nothing read is not handled: the start is told to ask again.
  const BOOL answered = !quitting && flutter_view.window != nil && length > 0;
  if (answered) {
    if (request[0] != RIFT_LAUNCH_STAY_HIDDEN) Show();
    if (length > 1) {
      // Never the link itself in the log: it carries an invite's code.
      rift_runner_log("single instance: a later start passed on a link");
      NSString *link = [[NSString alloc] initWithBytes:request + 1
                                                length:length - 1
                                              encoding:NSUTF8StringEncoding];
      if (link != nil) OpenLink(link);
    }
  }
  const char answer = answered ? RIFT_LAUNCH_DONE : RIFT_LAUNCH_QUITTING;
  write(fd, &answer, 1);
  close(fd);
}

static void Listen(const struct sockaddr_un *address) {
  // A file left by a copy that did not exit cleanly would stop this one
  // listening; nothing listens on it, and the lock says nobody else will.
  unlink(address->sun_path);
  const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return;
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  fcntl(fd, F_SETFL, O_NONBLOCK);
  if (bind(fd, (const struct sockaddr *)address, sizeof *address) != 0 ||
      listen(fd, 8) != 0) {
    NSLog(@"Rift: a later start will not reach this copy (%d)", errno);
    close(fd);
    return;
  }
  listen_fd = fd;
  listener = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0,
                                    dispatch_get_main_queue());
  dispatch_source_set_event_handler(listener, ^{
    OnLaunch();
  });
  dispatch_resume(listener);
}

BOOL RiftClaimSingleInstance(void) {
  struct sockaddr_un address;
  if (!SocketAddress(&address)) return YES;
  const BOOL minimized = rift_launch_minimized(Argc(), Argv());
  const char *link = rift_launch_link(Argc(), Argv());
  NSDate *giveUp = [NSDate dateWithTimeIntervalSinceNow:kWaitForQuit];
  while (YES) {
    const RiftHandOver answer = HandOver(&address, minimized, link);
    if (answer == RiftHandedOver) return NO;
    // Nobody listens and nobody else is taking the name: this copy takes it.
    // A copy holding the lock is starting, and listens in a moment.
    if (answer == RiftNobody && TakeLock(&address)) break;
    if (giveUp.timeIntervalSinceNow < 0) {
      NSLog(@"Rift: another copy on this profile is running and does not answer");
      return NO;
    }
    usleep(kRetry);
  }
  Listen(&address);
  return YES;
}

@implementation RiftSingleInstance

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  flutter_view = registrar.view;
  RiftSingleInstance *instance = [[RiftSingleInstance alloc] init];
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"rift/single_instance"
                                  binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];
  // The window's end is a quit too.
  [NSNotificationCenter.defaultCenter
      addObserverForName:NSApplicationWillTerminateNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                quitting = YES;
              }];
  // A link on this copy's own command line, as a later start's is handed on:
  // macOS gives an app its links as events, and app_links reads only those.
  // Once launched, so the delegate passes it to the plugins.
  const char *link = rift_launch_link(Argc(), Argv());
  if (link != NULL) {
    NSString *text = [NSString stringWithUTF8String:link];
    __block id observer = [NSNotificationCenter.defaultCenter
        addObserverForName:NSApplicationDidFinishLaunchingNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
                  [NSNotificationCenter.defaultCenter removeObserver:observer];
                  if (text != nil) OpenLink(text);
                }];
  }
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"quitting"]) {
    quitting = YES;
    result(nil);
  } else {
    result(FlutterMethodNotImplemented);
  }
}

@end
