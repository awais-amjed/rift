import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The web build has no `dart:ffi`, and one unconditional import of a file
/// that reaches it stops the whole web build from compiling, wherever in the
/// app it sits. A `kIsWeb` check does not help: it is decided when the app
/// runs, and the compiler has already refused. What reaches `dart:ffi` sits
/// behind `export 'x_stub.dart' if (dart.library.ffi) 'x_ffi.dart'`.
///
/// Message search did it once: its store imported `package:sqlite3/sqlite3.dart`,
/// and every chat cubit reached the store.
void main() {
  const ffiLibraries = [
    'dart:ffi',
    'package:ffi/',
    'package:sqlite3/sqlite3.dart',
  ];

  final files = <String, String>{
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart'))
        file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
  };

  /// The URI of each import or export in [source] that the web build takes:
  /// one chosen for a web library (`if (dart.library.js_interop) '...'`), or
  /// else the first.
  List<String> onWeb(String source) {
    final uris = <String>[];
    for (final m in RegExp(
      r"^(?:import|export)\s+'([^']+)'([^;]*);",
      multiLine: true,
    ).allMatches(source)) {
      var uri = m.group(1)!;
      for (final alt in RegExp(
        r"if\s*\(\s*dart\.library\.(\w+)\s*\)\s*'([^']+)'",
      ).allMatches(m.group(2)!)) {
        if (const {'js_interop', 'html', 'js'}.contains(alt.group(1))) {
          uri = alt.group(2)!;
          break;
        }
      }
      uris.add(uri);
    }
    return uris;
  }

  String resolve(String from, String uri) {
    if (uri.startsWith('package:rift/')) {
      return 'lib/${uri.substring('package:rift/'.length)}';
    }
    final parts = from.split('/')..removeLast();
    for (final part in uri.split('/')) {
      if (part == '..') {
        parts.removeLast();
      } else if (part != '.') {
        parts.add(part);
      }
    }
    return parts.join('/');
  }

  test('nothing the web build compiles reaches dart:ffi', () {
    // The path from main.dart to each file reached.
    final via = <String, String>{'lib/main.dart': 'lib/main.dart'};
    final waiting = ['lib/main.dart'];
    final reachesFfi = <String>[];
    while (waiting.isNotEmpty) {
      final file = waiting.removeLast();
      final source = files[file];
      if (source == null) continue;
      for (final uri in onWeb(source)) {
        if (ffiLibraries.any(uri.startsWith)) {
          reachesFfi.add('${via[file]} -> $uri');
          continue;
        }
        if (uri.startsWith('dart:') || uri.startsWith('package:')) {
          if (!uri.startsWith('package:rift/')) continue;
        }
        final next = resolve(file, uri);
        if (via.containsKey(next)) continue;
        via[next] = '${via[file]} -> ${next.split('/').last}';
        waiting.add(next);
      }
    }
    expect(reachesFfi, isEmpty);
  });
}
