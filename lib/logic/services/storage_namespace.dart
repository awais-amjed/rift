import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/repositories/secure_storage_repository.dart';
import 'dpapi_codec.dart';
import 'profile_secure_storage.dart';

/// Which of several identities on one machine this process belongs to.
///
/// Independent identities are kept apart by namespacing every storage axis —
/// secure storage, the hydrated-state directory, the central session key. The
/// namespace follows the build flavor by default (release = none, debug =
/// `dev`), and `RIFT_PROFILE` overrides it so several same-mode instances can
/// run side by side.
///
/// It lives here rather than in `AppBootstrap` because startup is no longer
/// the only place that needs it: the push background isolate is a second
/// process-like context with none of the app's state, and it has to arrive at
/// the same answer or it reads a different identity's seed.
class StorageNamespace {
  const StorageNamespace._();

  /// Resolve the suffix and point secure storage at it. Returns the suffix;
  /// an empty string is the release default, which keeps existing installs on
  /// their original paths.
  static String apply() {
    final suffix = SecureStorageRepository.resolveSuffix(
      envProfile: explicitProfile,
      releaseMode: kReleaseMode,
    );
    SecureStorageRepository.namespacePrefix =
        SecureStorageRepository.prefixForSuffix(suffix);
    return suffix;
  }

  /// The profile this process was told to be: `RIFT_PROFILE`, or failing that
  /// `--rift-profile=<name>` on the command line. The argument exists for
  /// Windows starting Rift to deliver a notification press, which passes no
  /// environment (`ToastIdentity.launchCommand`). Null for the default.
  static String? get explicitProfile {
    if (kIsWeb) return null;
    final env = Platform.environment['RIFT_PROFILE'];
    if (env != null && env.isNotEmpty) return env;
    return _argumentProfile;
  }

  static String? _argumentProfile;

  /// Takes `--rift-profile=<name>` from the app's arguments. Call from `main`
  /// before anything resolves the namespace.
  static void readArguments(List<String> args) {
    const flag = '--rift-profile=';
    for (final arg in args) {
      if (arg.startsWith(flag) && arg.length > flag.length) {
        _argumentProfile = arg.substring(flag.length);
      }
    }
  }

  /// Where this identity's secrets go ([secretsPlaceFor]): on Windows, sealed
  /// in a file in its own folder under Local AppData rather than the plugin's
  /// one file in Roaming AppData (see [ProfileSecureStorage]); in Rift Dev on
  /// the Mac, a plain file in its folder; elsewhere the plugin's own storage.
  /// Call after [apply] and before anything reads secure storage.
  static Future<void> useProfileSecureStorage(String suffix) async {
    if (kIsWeb) return;
    final place = secretsPlaceFor(
      _host,
      // A debug build only: Rift Dev's. A release build never keeps its
      // secrets unsealed, whatever it was built with.
      macDevFile:
          !kReleaseMode &&
          const bool.fromEnvironment('RIFT_MAC_SECRETS_IN_FILE'),
    );
    final file = switch (place) {
      SecretsPlace.plugin => null,
      _ => File('${await profileDirectory(suffix)}/secure_storage.dat'),
    };
    if (file == null) return;
    if (place == SecretsPlace.plainFile) {
      FlutterSecureStoragePlatform.instance = ProfileSecureStorage(
        file,
        codec: const UnsealedCodec(),
      );
      return;
    }
    final roaming = (await getApplicationSupportDirectory()).path;
    FlutterSecureStoragePlatform.instance = ProfileSecureStorage(
      file,
      codec: const DpapiCodec(),
      legacyFile: File('$roaming/flutter_secure_storage.dat'),
      legacyKeys: SecureStorageRepository.namespacedKeys,
    );
  }

  /// Where [platform] keeps the secrets. A Mac's are in the login keychain,
  /// which without an Apple Team ID asks for the login password after every
  /// update (Dec 1 2026). People accept that once per update; a developer
  /// rebuilding all day cannot, so Rift Dev (`scripts/macos/run.sh`, which
  /// sets `RIFT_MAC_SECRETS_IN_FILE`) keeps them in a file only its user can
  /// reach, as Linux's keyring and Windows' DPAPI file also allow.
  static SecretsPlace secretsPlaceFor(
    TargetPlatform platform, {
    required bool macDevFile,
  }) => switch (platform) {
    TargetPlatform.windows => SecretsPlace.sealedFile,
    TargetPlatform.macOS when macDevFile => SecretsPlace.plainFile,
    _ => SecretsPlace.plugin,
  };

  /// Where this identity's files go. Not for web, which has no filesystem —
  /// callers guard on [kIsWeb] and use the browser's own storage instead.
  static Future<String> profileDirectory(String suffix) async {
    final base = (await _baseDirectory()).path;
    return suffix.isEmpty ? base : '$base/rift_$suffix';
  }

  /// Where files every profile on this device shares go — the downloaded
  /// models (`ModelRepository`). Nothing personal belongs here. Not for web.
  static Future<String> sharedDirectory() async =>
      (await _baseDirectory()).path;

  /// Which folder holds Rift's files on [platform].
  ///
  /// On phones, the app's own documents folder, which is the app's by
  /// construction (sandboxed). On a desktop, "documents" is the person's own
  /// Documents folder: a release build would scatter its files among theirs,
  /// on Windows it is often synced to OneDrive, which would upload Rift's state
  /// and saved conversations, and on the Mac, where Rift is not sandboxed,
  /// macOS asked the person to let Rift into it on the first start.
  ///
  /// So Windows uses Local AppData (`%LOCALAPPDATA%\com.codingfries\rift`),
  /// which never roams or syncs (path_provider calls it the cache directory,
  /// but Windows does not clear it); Linux the XDG data directory
  /// (`~/.local/share/com.codingfries.rift`); the Mac Application Support
  /// (`~/Library/Application Support/<bundle id>`, so a dev build's files are
  /// apart from a real Rift's).
  static AppFolder baseFolderFor(TargetPlatform platform) => switch (platform) {
    TargetPlatform.windows => AppFolder.cache,
    TargetPlatform.linux || TargetPlatform.macOS => AppFolder.support,
    _ => AppFolder.documents,
  };

  static Future<Directory> _baseDirectory() => switch (baseFolderFor(_host)) {
    AppFolder.cache => getApplicationCacheDirectory(),
    AppFolder.support => getApplicationSupportDirectory(),
    AppFolder.documents => getApplicationDocumentsDirectory(),
  };
}

/// The platform this runs on, from `dart:io`. Not [defaultTargetPlatform],
/// which a debug build's platform override changes while it runs: a Linux
/// client pretending to be a phone would move its files into Documents.
TargetPlatform get _host {
  if (Platform.isWindows) return TargetPlatform.windows;
  if (Platform.isMacOS) return TargetPlatform.macOS;
  if (Platform.isLinux) return TargetPlatform.linux;
  if (Platform.isIOS) return TargetPlatform.iOS;
  if (Platform.isFuchsia) return TargetPlatform.fuchsia;
  return TargetPlatform.android;
}

/// The path_provider folder a platform keeps Rift's files in
/// ([StorageNamespace.baseFolderFor]).
enum AppFolder { documents, support, cache }

/// Where a platform keeps Rift's secrets ([StorageNamespace.secretsPlaceFor]):
/// flutter_secure_storage's own store, a file sealed for the user, or a plain
/// file (Rift Dev on the Mac only).
enum SecretsPlace { plugin, sealedFile, plainFile }
