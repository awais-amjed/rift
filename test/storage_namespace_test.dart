import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/repositories/secure_storage_repository.dart';
import 'package:rift/logic/services/storage_namespace.dart';

void main() {
  group('storage namespace isolation', () {
    test('defaults follow the build flavor when RIFT_PROFILE is unset', () {
      expect(
        SecureStorageRepository.resolveSuffix(
          envProfile: null,
          releaseMode: true,
        ),
        '',
      );
      expect(
        SecureStorageRepository.resolveSuffix(
          envProfile: null,
          releaseMode: false,
        ),
        'dev',
      );
    });

    test('an empty RIFT_PROFILE is treated as unset', () {
      expect(
        SecureStorageRepository.resolveSuffix(
          envProfile: '',
          releaseMode: true,
        ),
        '',
      );
      expect(
        SecureStorageRepository.resolveSuffix(
          envProfile: '',
          releaseMode: false,
        ),
        'dev',
      );
    });

    test(
      'RIFT_PROFILE overrides the flavor (so same-mode instances isolate)',
      () {
        expect(
          SecureStorageRepository.resolveSuffix(
            envProfile: 'a',
            releaseMode: true,
          ),
          'a',
        );
        expect(
          SecureStorageRepository.resolveSuffix(
            envProfile: 'b',
            releaseMode: true,
          ),
          'b',
        );
        // two release instances with different profiles must differ
        expect(
          SecureStorageRepository.resolveSuffix(
            envProfile: 'a',
            releaseMode: true,
          ),
          isNot(
            SecureStorageRepository.resolveSuffix(
              envProfile: 'b',
              releaseMode: true,
            ),
          ),
        );
      },
    );

    test('prefixForSuffix keeps the release default un-namespaced', () {
      expect(SecureStorageRepository.prefixForSuffix(''), '');
      expect(SecureStorageRepository.prefixForSuffix('dev'), 'dev.');
      expect(SecureStorageRepository.prefixForSuffix('a'), 'a.');
    });

    test(
      'a profile named on the command line counts, for a press that starts Rift',
      () {
        StorageNamespace.readArguments(['-Embedding']);
        expect(StorageNamespace.explicitProfile, isNull);
        StorageNamespace.readArguments(['--rift-profile=wa', '-Embedding']);
        expect(StorageNamespace.explicitProfile, 'wa');
      },
      skip: (Platform.environment['RIFT_PROFILE'] ?? '').isNotEmpty
          ? 'RIFT_PROFILE is set, and wins'
          : false,
    );
  });

  group('where a profile\'s files go', () {
    test('desktops keep them out of the person\'s Documents folder', () {
      expect(
        StorageNamespace.baseFolderFor(TargetPlatform.linux),
        AppFolder.support,
      );
      expect(
        StorageNamespace.baseFolderFor(TargetPlatform.windows),
        AppFolder.cache,
      );
      // Not sandboxed, so Documents is the person's own: macOS asked for
      // access to it on the first start (Dec 1 2026).
      expect(
        StorageNamespace.baseFolderFor(TargetPlatform.macOS),
        AppFolder.support,
      );
    });

    test('Windows seals its secrets in a file of its own', () {
      for (final devFile in [false, true]) {
        expect(
          StorageNamespace.secretsPlaceFor(
            TargetPlatform.windows,
            macDevFile: devFile,
          ),
          SecretsPlace.sealedFile,
        );
      }
    });

    test('a Mac keeps the keychain unless the dev build asks for a file', () {
      // Without an Apple Team ID every rebuild asks for the login password
      // before the keychain answers (Dec 1 2026), so Rift Dev keeps a file.
      expect(
        StorageNamespace.secretsPlaceFor(
          TargetPlatform.macOS,
          macDevFile: false,
        ),
        SecretsPlace.plugin,
      );
      expect(
        StorageNamespace.secretsPlaceFor(
          TargetPlatform.macOS,
          macDevFile: true,
        ),
        SecretsPlace.plainFile,
      );
    });

    test('the dev flag means nothing off the Mac', () {
      for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
        expect(
          StorageNamespace.secretsPlaceFor(platform, macDevFile: true),
          SecretsPlace.plugin,
        );
      }
    });

    test('phones keep the app\'s own documents folder', () {
      expect(
        StorageNamespace.baseFolderFor(TargetPlatform.android),
        AppFolder.documents,
      );
      expect(
        StorageNamespace.baseFolderFor(TargetPlatform.iOS),
        AppFolder.documents,
      );
    });
  });
}
