import 'dart:typed_data';
import 'dart:ui' as ui;

/// The icon a share says it shows, made small enough to travel (#24): a PNG
/// of [max] px at most on its long side, shrunk by the engine's own decoder
/// so it works the same on every platform.
class ShareIcon {
  const ShareIcon._();

  /// [bytes] (PNG, JPEG, …) as a PNG no larger than [max] on its long side,
  /// or null when it is no picture.
  static Future<Uint8List?> fit(Uint8List bytes, {int max = 48}) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0) return null;
      final scale = width >= height ? max / width : max / height;
      final codec = scale >= 1
          ? await descriptor.instantiateCodec()
          : await descriptor.instantiateCodec(
              targetWidth: (width * scale).round().clamp(1, max),
              targetHeight: (height * scale).round().clamp(1, max),
            );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      frame.image.dispose();
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
}
