/// What a browser's own picker chose to share, behind a conditional export
/// (#24): the screen track's `displaySurface`, which flutter_webrtc's
/// `getSettings` leaves out. Only the web asks; off it there is no answer.
///
/// The stub is what native compiles against, so nothing here reaches
/// `dart:js_interop` off the web.
library;

export 'share_surface_stub.dart'
    if (dart.library.js_interop) 'share_surface_web.dart';
