import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A server never learns who somebody is on Rift: nothing ties a member to
/// a central account, and nobody in a server should be able to look theirs
/// up. A member's menu once had "Add on Rift", which typed their server
/// name into the add-friend box as a guess at their handle; a guess like
/// that is how one person's server name finds another's account. So what
/// shows a server's people reaches nothing of the Rift account.
void main() {
  const serverPeople = [
    'lib/presentation/screens/home/sidebar',
    'lib/presentation/screens/home/members_sidebar',
    'lib/presentation/screens/home/participants_grid',
    'lib/presentation/screens/home/channels',
    'lib/presentation/screens/home/profile/person/member_profile_dialog.dart',
  ];

  List<File> dartFiles(String path) {
    if (path.endsWith('.dart')) return [File(path)];
    return [
      for (final file in Directory(path).listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart')) file,
    ];
  }

  test("a server's people lead to no Rift account", () {
    final offenders = <String>[
      for (final path in serverPeople)
        for (final file in dartFiles(path))
          if (file.readAsStringSync().contains('central_dm/')) file.path,
    ];
    expect(offenders, isEmpty);
  });

  test('no menu offers to add a member on Rift', () {
    final offenders = <String>[
      for (final path in serverPeople)
        for (final file in dartFiles(path))
          if (file.readAsStringSync().contains("'Add on Rift'")) file.path,
    ];
    expect(offenders, isEmpty);
  });
}
