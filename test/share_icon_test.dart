import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/share_icon.dart';

Future<Uint8List> pngOf(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF3366CC),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<(int, int)> sizeOf(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  return (frame.image.width, frame.image.height);
}

/// A share's icon is a PNG of 48 px at most on its long side (#24).
void main() {
  testWidgets('a large square icon shrinks to 48', (tester) async {
    await tester.runAsync(() async {
      final out = await ShareIcon.fit(await pngOf(256, 256));
      expect(await sizeOf(out!), (48, 48));
    });
  });

  testWidgets('a wide icon keeps its shape on the long side', (tester) async {
    await tester.runAsync(() async {
      final out = await ShareIcon.fit(await pngOf(200, 100));
      expect(await sizeOf(out!), (48, 24));
    });
  });

  testWidgets('a small icon keeps its size', (tester) async {
    await tester.runAsync(() async {
      final out = await ShareIcon.fit(await pngOf(32, 32));
      expect(await sizeOf(out!), (32, 32));
    });
  });

  testWidgets('bytes that are no picture give null', (tester) async {
    await tester.runAsync(() async {
      expect(await ShareIcon.fit(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });
  });
}
