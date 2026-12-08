library;

import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/dart_webrtc.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// `monitor`, `window` or `browser` (a tab), as the browser reports the
/// screen track it captured; null where it does not say.
String? displaySurfaceOf(rtc.MediaStreamTrack track) {
  if (track is! MediaStreamTrackWeb) return null;
  final settings = track.jsTrack.getSettings();
  if (!settings.has('displaySurface')) return null;
  return settings.displaySurface;
}
