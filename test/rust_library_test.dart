import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/rust_library.dart';

void main() {
  test('the Mac opens the Rust library from the process', () {
    expect(rustLibraryFor(TargetPlatform.macOS), isNotNull);
  });

  test('every other platform keeps the bridge\'s own loader', () {
    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      expect(rustLibraryFor(platform), isNull, reason: '$platform');
    }
  });
}
