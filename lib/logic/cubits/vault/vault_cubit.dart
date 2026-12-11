import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/classes/backup_file.dart';
import '../../../data/classes/encrypted_seed.dart';
import '../../../data/classes/encrypted_vault.dart';
import '../../../data/classes/resolved_invite.dart';
import '../../../data/classes/stored_vault.dart';
import '../../../data/enums/auth_status.dart';
import '../../../data/enums/error_code.dart';
import '../../../data/repositories/secure_storage_repository.dart';
import '../../../data/repositories/server_pass_repository.dart';
import '../../../data/repositories/server_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../logic/helper_methods.dart';
import '../../../logic/services/backup_merge.dart';
import '../../../logic/services/call_clip/clip_library.dart';
import '../../../logic/services/media_store.dart';
import '../../../logic/services/message_cache.dart';
import '../../../logic/services/search/search_index.dart';

part 'vault_auth.dart';
part 'vault_backup.dart';
part 'vault_creation.dart';
part 'vault_identity.dart';
part 'vault_recovery.dart';
part 'vault_state.dart';

/// Manages the user's encrypted vault: creation, server identity derivation,
/// SIWS login, and backup export/import.
class VaultCubit extends Cubit<VaultState>
    with
        _VaultCreationMixin,
        _VaultIdentityMixin,
        _VaultAuthMixin,
        _VaultBackupMixin,
        _VaultRecoveryMixin {
  @override
  final CryptoRepository _crypto;
  @override
  final SecureStorageRepository _storage;
  @override
  final ServerRepository _serverRepo;
  @override
  final SessionRepository _session;
  @override
  final ServerPassRepository _passRepo;

  /// In-memory cache of derived keypairs per host to avoid redundant derivation.
  @override
  final Map<String, ServerIdentity> _identityCache = {};

  /// In-memory cache of derived X25519 chat identities per host.
  @override
  final Map<String, ChatIdentity> _chatIdentityCache = {};

  /// Called after a successful [importBackup] to reconcile the server list.
  /// Receives the full server metadata maps from the backup.
  @override
  void Function(ServerManifest)? _onServersImported;

  void setOnServersImported(void Function(ServerManifest) callback) {
    _onServersImported = callback;
  }

  /// Called during [exportBackup] to capture the current server list.
  @override
  ServerManifest Function()? _getServersForExport;

  void setGetServersForExport(ServerManifest Function() callback) {
    _getServersForExport = callback;
  }

  /// Called after the vault blob is re-encrypted (server joined, key rotated).
  /// Wired to the cloud auto-backup in main.dart.
  void Function()? _onVaultChanged;

  void setOnVaultChanged(void Function() callback) {
    _onVaultChanged = callback;
  }

  VaultCubit({
    CryptoRepository? crypto,
    SecureStorageRepository? storage,
    ServerRepository? serverRepo,
    SessionRepository? session,
    ServerPassRepository? passRepo,
  }) : _crypto = crypto ?? CryptoRepository(),
       _storage = storage ?? SecureStorageRepository(),
       _serverRepo = serverRepo ?? ServerRepository(),
       _session = session ?? SessionRepository(storage: storage),
       _passRepo = passRepo ?? ServerPassRepository(),
       super(const VaultState());

  // ── Vault persistence helpers ─────────────────────────────

  /// Adds a joined server entry and re-encrypts the vault blob.
  ///
  /// The list holds hosts. A host learnt from the cloud arrived as the server's
  /// URL, so it is cut down to one here, or `_joinedHost` never matched it.
  @override
  Future<void> _addServerToVault(String host, {String version = 'v1'}) async {
    await _storage.addJoinedServer(joinedHostOf(host), version);
    await _syncVaultBlob();
  }

  /// [entry] as the host the joined list records, whether it was stored as
  /// one or, before Nov 22 2026, as a whole URL.
  static String joinedHostOf(String entry) {
    if (!entry.contains('://')) return entry;
    final host = Uri.tryParse(entry)?.host ?? '';
    return host.isEmpty ? entry : host;
  }

  // ── Wraps ─────────────────────────────────────────────────

  /// Marks the seed or recovery wrap as just changed, so a backup carrying an
  /// older pair cannot put it back (`compareWraps`). [seedWrapEmail] is the
  /// account the seed is now wrapped for, null for a typed password; a change
  /// to the recovery wrap alone keeps the stored one ([keepEmail]).
  @override
  Future<void> _touchWraps({
    String? seedWrapEmail,
    bool keepEmail = false,
  }) async {
    final last = await _storage.getWrapsAt();
    final now = DateTime.now().millisecondsSinceEpoch;
    await _storage.saveWrapsAt(now > last ? now : last + 1);
    if (!keepEmail) await _storage.saveSeedWrapEmail(seedWrapEmail);
  }

  /// The account whose derived password wraps the seed here, or null when a
  /// typed password does. Its email is the salt of that derivation, which is
  /// why it is kept after the session that knew it has gone.
  Future<String?> seedWrapEmail() => _storage.getSeedWrapEmail();

  /// Records that the seed is wrapped for [email]'s account, for a wrap made
  /// before that was recorded.
  Future<void> noteSeedWrapEmail(String email) =>
      _storage.saveSeedWrapEmail(email);

  /// Records a host this identity has joined *elsewhere*, learnt from the
  /// cloud copy rather than from registering here.
  ///
  /// Without it the merged server list and the vault blob disagree, and the
  /// blob is the only thing a v1 restore has to go on.
  Future<void> noteJoinedHost(String host, {String version = 'v1'}) =>
      _addServerToVault(host, version: version);

  /// Re-encrypts the vault blob from the current joined_servers list.
  /// Uses HMAC(masterSeed, "vault:v1") — always available without a password.
  Future<void> _syncVaultBlob() async {
    if (state.masterSeed == null) return;

    final masterSeed = CryptoRepository.fromBase64(state.masterSeed!);
    final vaultKey = await _crypto.deriveLocalVaultKey(masterSeed);

    final servers = await _storage.getJoinedServers();
    final payload = jsonEncode({
      'joined_servers': servers
          .map((s) => {'url': s.url, 'version': s.version})
          .toList(),
    });

    final encrypted = await _crypto.encrypt(plaintext: payload, key: vaultKey);
    await _storage.saveEncryptedVault(
      EncryptedVault(
        ciphertext: CryptoRepository.toBase64(encrypted.ciphertext),
        iv: CryptoRepository.toBase64(encrypted.iv),
      ),
    );

    _onVaultChanged?.call();
  }

  @override
  Future<List<({String url, String version})>> getJoinedServers() =>
      _storage.getJoinedServers();

  /// Wipes all secure storage and resets to [AuthStatus.fresh], sending the
  /// user back to onboarding.
  ///
  /// Used by "sign out of this device" (safe — the cloud backup preserves the
  /// identity) and by the debug reset. For a privacy-mode vault with no backup
  /// this destroys the identity permanently, so callers must confirm first.
  Future<void> resetVault() async {
    HelperMethods.printDebug(
      '[VaultCubit] resetVault() — wiping secure storage',
    );
    await _storage.deleteAll();
    await _forgetIdentity();
    emit(const VaultState(status: AuthStatus.fresh));
  }

  /// Takes away what this device kept of the identity that is leaving it:
  /// by a reset, or by a backup of another identity restored over it.
  @override
  Future<void> _forgetIdentity() async {
    _identityCache.clear();
    _chatIdentityCache.clear();
    // Decrypted attachment bytes outlive the cubits that fetched them, so the
    // keys going away has to take the plaintext with it.
    await MediaStore.attachments.clear();
    // The pictures this device has seen say whom it has seen, on disk too.
    await MediaStore.images.clear();
    // So do the conversations saved on this device, which the seed going
    // away is the only key to.
    await MessageCache.instance.clear();
    // And the search index, more of the same history under the same seed.
    await SearchIndex.instance.clear();
    // And the clips of calls it kept, sealed under the same seed.
    await ClipLibrary.instance.wipe();
  }
}
