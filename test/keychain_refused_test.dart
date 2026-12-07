import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rift/data/repositories/secure_storage_repository.dart';

void main() {
  // What flutter_secure_storage threw on a Mac when the keychain's password
  // prompt was cancelled (Dec 7 2026): Export showed it word for word.
  final cancelled = PlatformException(
    code: 'Unexpected security result code',
    message: 'Code: -128, Message: User canceled the operation.',
    details: -128,
  );

  test('a cancelled keychain prompt is told in plain words', () {
    expect(SecureStorageRepository.keychainPromptCancelled(cancelled), isTrue);
    final text = SecureStorageRepository.describeReadFailure(cancelled);
    expect(text, isNot(contains('PlatformException')));
    expect(text, contains('keychain'));
  });

  test('any other failure keeps its own words', () {
    final other = PlatformException(code: 'x', message: 'disk full');
    expect(SecureStorageRepository.keychainPromptCancelled(other), isFalse);
    expect(
      SecureStorageRepository.describeReadFailure(other),
      other.toString(),
    );
    expect(
      SecureStorageRepository.keychainPromptCancelled(StateError('-128')),
      isFalse,
    );
  });
}
