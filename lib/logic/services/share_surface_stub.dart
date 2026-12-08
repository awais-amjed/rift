import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// Off the web a share's picker is Rift's or the desktop's, never a browser's.
String? displaySurfaceOf(rtc.MediaStreamTrack track) => null;
