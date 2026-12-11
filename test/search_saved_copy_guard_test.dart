import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A conversation's saved copy is a head start drawn before the fresh page,
/// and it can be old: a message deleted while the conversation was closed is
/// still in it. Each chat cubit's `_decryptRows` feeds what it opens to the
/// search index, so a saved copy going through it put deleted messages back
/// into search after the catch-up had taken them out. A saved copy is opened
/// with `_openRows`, which does not feed.
void main() {
  List<File> dartFiles(String dir) => [
    for (final file in Directory(dir).listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart')) file,
  ];

  /// The arguments of every `name(` call in [source], parentheses balanced.
  List<String> callsOf(String name, String source) {
    final calls = <String>[];
    var from = 0;
    while (true) {
      final at = source.indexOf('$name(', from);
      if (at < 0) return calls;
      var depth = 0;
      var i = at + name.length;
      for (; i < source.length; i++) {
        if (source[i] == '(') depth++;
        if (source[i] == ')' && --depth == 0) break;
      }
      calls.add(source.substring(at, i + 1));
      from = i;
    }
  }

  test('no saved copy is opened through the feeding path', () {
    final offenders = <String>[];
    for (final file in dartFiles('lib/logic/cubits')) {
      for (final call in callsOf('_decryptRows', file.readAsStringSync())) {
        if (call.contains('rowsOf')) offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);
  });

  test('the guard finds the saved copies it is about', () {
    final opened = <String>[];
    for (final file in dartFiles('lib/logic/cubits')) {
      for (final call in callsOf('_openRows', file.readAsStringSync())) {
        if (call.contains('rowsOf')) opened.add(file.path);
      }
    }
    // A channel's, a server DM's and a Rift DM's saved copy.
    expect(opened, hasLength(3));
  });
}
