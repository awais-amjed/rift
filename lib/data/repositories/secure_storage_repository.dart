import 'dart:convert';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../classes/encrypted_seed.dart';
import '../classes/encrypted_vault.dart';
import '../classes/stored_vault.dart';

/// Where the Mac keeps Rift's secrets: the login keychain, under [account].
///
/// The data-protection keychain, the plugin's default, needs an Apple Team ID
/// in the app's signature, which Rift does not have; the login keychain ties
/// the items to Rift's own certificate instead. The account keeps a dev
/// build's items (`--dart-define=RIFT_MAC_KEYCHAIN=com.codingfries.rift.dev`,
/// `scripts/macos/run.sh`) apart from a real Rift's.
MacOsOptions secureStorageMacOptions({
  String account = const String.fromEnvironment(
    'RIFT_MAC_KEYCHAIN',
    defaultValue: 'com.codingfries.rift',
  ),
}) => MacOsOptions(usesDataProtectionKeychain: false, accountName: account);

/// Repository wrapping platform-secure key/value storage.
///
/// Stores the unencrypted master seed (for daily use without password),
/// the encrypted vault blob (silently re-encrypted, key = HMAC(masterSeed)),
/// the encrypted seed blob (password-protected, for backup export),
/// and the joined servers list.
///
/// Instances namespace their keys so independent identities can coexist on one
/// machine's shared keyring. The prefix defaults to the build flavor (release =
/// none, debug = `dev.`) but is overridden at startup by `RIFT_PROFILE` (see
/// `main.dart`) so multiple same-mode instances can each be isolated.
class SecureStorageRepository {
  /// Whether [error] is the Mac's keychain prompt being cancelled
  /// (`errSecUserCanceled`, -128): a build the keychain has not seen yet asks
  /// for the login password the first time it reads each item.
  static bool keychainPromptCancelled(Object error) =>
      error is PlatformException &&
      (error.details == -128 || (error.message ?? '').contains('-128'));

  /// What to tell the person when reading the keychain failed with [error].
  static String describeReadFailure(Object error) =>
      keychainPromptCancelled(error)
      ? 'Rift needs your Mac password to read your vault from the keychain. '
            'Try again and allow it.'
      : error.toString();

  /// Key namespace prefix (e.g. `''`, `'dev.'`, `'a.'`). Set once at startup
  /// before any storage access; defaults to the build-flavor value so behaviour
  /// is unchanged when `RIFT_PROFILE` is unset.
  static String namespacePrefix = kReleaseMode ? '' : 'dev.';

  /// Resolve the storage namespace suffix: an explicit `RIFT_PROFILE`
  /// ([envProfile]) wins; otherwise it follows the build flavor — `''` for
  /// release (the original, un-namespaced install) and `'dev'` for debug.
  static String resolveSuffix({String? envProfile, required bool releaseMode}) {
    if (envProfile != null && envProfile.isNotEmpty) return envProfile;
    return releaseMode ? '' : 'dev';
  }

  /// The key prefix for a given [suffix] (`''` → none, else `'<suffix>.'`).
  static String prefixForSuffix(String suffix) =>
      suffix.isEmpty ? '' : '$suffix.';

  /// Every key this build's namespace owns — what Windows takes out of the
  /// old shared file when it moves this profile's values to a file of its own
  /// (see `ProfileSecureStorage`).
  static Set<String> get namespacedKeys => {
    for (final name in const [
      'master_seed',
      'encrypted_vault',
      'encrypted_seed',
      'joined_servers',
      'recovery_seed',
      'pending_recovery_key',
      'wraps_at',
      'seed_wrap_email',
      'vault_journal',
    ])
      '$namespacePrefix$name',
  };

  String get _keyMasterSeed => '${namespacePrefix}master_seed';
  String get _keyEncryptedVault => '${namespacePrefix}encrypted_vault';
  String get _keyEncryptedSeed => '${namespacePrefix}encrypted_seed';
  String get _keyJoinedServers => '${namespacePrefix}joined_servers';
  String get _keyRecoverySeed => '${namespacePrefix}recovery_seed';
  String get _keyPendingRecoveryKey => '${namespacePrefix}pending_recovery_key';
  String get _keyWrapsAt => '${namespacePrefix}wraps_at';
  String get _keySeedWrapEmail => '${namespacePrefix}seed_wrap_email';
  String get _keyVaultJournal => '${namespacePrefix}vault_journal';

  final FlutterSecureStorage _storage;

  /// `resetOnError: false` because the plugin's default answers a value it
  /// cannot decrypt on Android by deleting *everything* it holds and reading
  /// back null: a keystore hiccup became a device with no vault, which the app
  /// then offered to create afresh. A read that fails now throws, and the
  /// vault says it cannot read its keys instead (`AuthStatus.unreadable`).
  SecureStorageRepository({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          FlutterSecureStorage(
            aOptions: const AndroidOptions(resetOnError: false),
            mOptions: secureStorageMacOptions(),
          );

  // ── Whole vault ──────────────────────────────────────────

  /// Replaces every stored value of the vault with [vault], as one change.
  ///
  /// The record is written whole into one value first and taken away last,
  /// so a kill anywhere between leaves either the old vault untouched or the
  /// journal for [finishInterruptedReplace] to apply on the next start.
  Future<void> replaceVault(StoredVault vault) async {
    await _storage.write(
      key: _keyVaultJournal,
      value: jsonEncode(vault.toJson()),
    );
    await _apply(vault);
    await _storage.delete(key: _keyVaultJournal);
  }

  /// Applies a [replaceVault] that a kill cut short. Called before the vault
  /// is read at start; does nothing when there was none.
  Future<void> finishInterruptedReplace() async {
    final raw = await _storage.read(key: _keyVaultJournal);
    if (raw == null) return;
    await _apply(StoredVault.fromJson(jsonDecode(raw) as Map<String, dynamic>));
    await _storage.delete(key: _keyVaultJournal);
  }

  Future<void> _apply(StoredVault v) async {
    await _saveJoinedServers(v.joinedServers);
    await saveEncryptedSeed(v.seed);
    await saveEncryptedVault(v.vault);
    if (v.recovery != null) {
      await saveRecoverySeed(v.recovery!);
    } else {
      await deleteRecoverySeed();
    }
    if (v.pendingRecoveryKey != null) {
      await savePendingRecoveryKey(v.pendingRecoveryKey!);
    } else {
      await clearPendingRecoveryKey();
    }
    await saveWrapsAt(v.wrapsAt);
    await saveSeedWrapEmail(v.seedWrapEmail);
    // Last: a seed present is what makes a start read the vault as there.
    await saveMasterSeed(v.masterSeed);
  }

  // ── Wraps ─────────────────────────────────────────────────

  /// When the seed and recovery wraps last changed here, in milliseconds.
  ///
  /// Each device uploads the wraps it holds, so without a clock a phone that
  /// never heard of a new recovery key put the old one back in the cloud on
  /// its next backup. A backup carries the clock with the wraps, and the
  /// newer pair wins on both sides (`VaultCubit.compareWraps`). 0 means
  /// unknown: older than anything that carries one.
  Future<int> getWrapsAt() async =>
      int.tryParse(await _storage.read(key: _keyWrapsAt) ?? '') ?? 0;

  Future<void> saveWrapsAt(int at) =>
      _storage.write(key: _keyWrapsAt, value: '$at');

  /// The account whose derived password wraps the seed, or null when the
  /// password typed into privacy mode wraps it directly.
  ///
  /// Kept because the email is the salt of that derivation and the session
  /// that knew it can end: after the account was signed out elsewhere, Change
  /// password refused the right password for good.
  Future<String?> getSeedWrapEmail() => _storage.read(key: _keySeedWrapEmail);

  Future<void> saveSeedWrapEmail(String? email) => email == null
      ? _storage.delete(key: _keySeedWrapEmail)
      : _storage.write(key: _keySeedWrapEmail, value: email);

  // ── Recovery key ─────────────────────────────────────────

  /// The master seed wrapped under the recovery key.
  ///
  /// Same shape as the password blob and stored beside it, because it is the
  /// same thing: `Argon2id(recoveryKey, salt)` over the same plaintext. Absent
  /// on vaults created before recovery keys, which is why every read of it is
  /// nullable rather than an error.
  Future<void> saveRecoverySeed(EncryptedSeed seed) =>
      _storage.write(key: _keyRecoverySeed, value: jsonEncode(seed.toJson()));

  Future<void> deleteRecoverySeed() => _storage.delete(key: _keyRecoverySeed);

  Future<EncryptedSeed?> getRecoverySeed() async {
    final raw = await _storage.read(key: _keyRecoverySeed);
    if (raw == null) return null;
    return EncryptedSeed.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// A generated recovery key that the person has not confirmed seeing yet.
  ///
  /// **Deliberately persisted in the clear, and deliberately temporary.** It
  /// sits next to the master seed, which is also in the clear here — so it
  /// gives away nothing that device access did not already give away. What it
  /// buys is that a crash, a force-quit or a flat battery between "your key is
  /// XXXXX-…" and "I have written it down" does not silently leave somebody
  /// with a recovery blob whose key no living thing knows. It is deleted the
  /// moment they acknowledge it.
  Future<void> savePendingRecoveryKey(String key) =>
      _storage.write(key: _keyPendingRecoveryKey, value: key);

  Future<String?> getPendingRecoveryKey() =>
      _storage.read(key: _keyPendingRecoveryKey);

  Future<void> clearPendingRecoveryKey() =>
      _storage.delete(key: _keyPendingRecoveryKey);

  // ── Master Seed ──────────────────────────────────────────

  /// Save the base64-encoded master seed.
  Future<void> saveMasterSeed(String base64Seed) =>
      _storage.write(key: _keyMasterSeed, value: base64Seed);

  /// Read the base64-encoded master seed, or null if not set.
  Future<String?> getMasterSeed() => _storage.read(key: _keyMasterSeed);

  /// Whether a master seed has been stored (i.e. vault was created).
  Future<bool> hasVault() async =>
      await _storage.read(key: _keyMasterSeed) != null;

  // ── Encrypted Vault ──────────────────────────────────────

  /// Persist the encrypted vault blob (key = HMAC(masterSeed, "vault:v1")).
  Future<void> saveEncryptedVault(EncryptedVault vault) => _storage.write(
    key: _keyEncryptedVault,
    value: jsonEncode(vault.toJson()),
  );

  /// Read the encrypted vault blob, or null if not set.
  Future<EncryptedVault?> getEncryptedVault() async {
    final raw = await _storage.read(key: _keyEncryptedVault);
    if (raw == null) return null;
    return EncryptedVault.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  // ── Encrypted Seed ────────────────────────────────────────

  /// Persist the encrypted seed blob (key = Argon2id(password, salt)).
  Future<void> saveEncryptedSeed(EncryptedSeed seed) =>
      _storage.write(key: _keyEncryptedSeed, value: jsonEncode(seed.toJson()));

  /// Read the encrypted seed blob, or null if not set.
  Future<EncryptedSeed?> getEncryptedSeed() async {
    final raw = await _storage.read(key: _keyEncryptedSeed);
    if (raw == null) return null;
    return EncryptedSeed.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  // ── Joined Servers ────────────────────────────────────────

  /// Add a server to the joined servers list.
  Future<void> addJoinedServer(String host, String version) async {
    final servers = await getJoinedServers();

    // Don't add duplicates
    if (servers.any((s) => s.url == host)) return;

    servers.add((url: host, version: version));
    await _saveJoinedServers(servers);
  }

  /// Get the list of joined servers (host + version for key derivation).
  Future<List<({String url, String version})>> getJoinedServers() async {
    final raw = await _storage.read(key: _keyJoinedServers);
    if (raw == null) return [];

    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) {
      final map = e as Map<String, dynamic>;
      return (url: map['url'] as String, version: map['version'] as String);
    }).toList();
  }

  /// Replace the entire joined servers list (used during backup import).
  Future<void> setJoinedServers(List<({String url, String version})> servers) =>
      _saveJoinedServers(servers);

  /// Update the key derivation version for a server (after key rotation).
  Future<void> updateServerVersion(String host, String newVersion) async {
    final servers = await getJoinedServers();
    final updated = servers.map((s) {
      if (s.url == host) return (url: s.url, version: newVersion);
      return s;
    }).toList();
    await _saveJoinedServers(updated);
  }

  Future<void> _saveJoinedServers(
    List<({String url, String version})> servers,
  ) => _storage.write(
    key: _keyJoinedServers,
    value: jsonEncode(
      servers.map((s) => {'url': s.url, 'version': s.version}).toList(),
    ),
  );

  // ── Wipe ─────────────────────────────────────────────────

  /// Delete all stored secrets (for testing / account reset).
  ///
  /// Deletes only this build's namespaced keys — `_storage.deleteAll()` would
  /// also wipe the other build flavor's secrets from the shared keyring.
  Future<void> deleteAll() => Future.wait([
    _storage.delete(key: _keyMasterSeed),
    _storage.delete(key: _keyEncryptedVault),
    _storage.delete(key: _keyEncryptedSeed),
    _storage.delete(key: _keyJoinedServers),
    _storage.delete(key: _keyRecoverySeed),
    _storage.delete(key: _keyPendingRecoveryKey),
    _storage.delete(key: _keyWrapsAt),
    _storage.delete(key: _keySeedWrapEmail),
    _storage.delete(key: _keyVaultJournal),
  ]);
}
