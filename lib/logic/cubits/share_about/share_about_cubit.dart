import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/classes/share_about.dart';
import '../../helper_methods.dart';
import '../../services/share_about_seal.dart';

part 'share_about_state.dart';

/// The key of [channelId] at [version], or null when this device has none.
typedef ShareAboutKeyFor =
    Future<Uint8List?> Function(String channelId, int version);

/// A member's share text and the channel it was sealed in.
typedef ShareAboutOffer = ({String channelId, String sealed});

/// Opens what other members' shares say they show (#24), for one server.
///
/// Two places carry the sealed text: the call's own participants, for the
/// call this device is in, and the voice list's broadcasts, for every other
/// channel. Both are fed in ([fromCall], [fromList]); the call's wins for a
/// person in both, since it is read straight off their share's connection,
/// and for a person in the call it is the only word: anybody on the server
/// can send a broadcast naming somebody else.
///
/// Each text is opened once. One sealed under a key version this device does
/// not hold yet is tried again every [retryEvery] until it opens or is
/// replaced: a rotation in a channel this device is not in rings no doorbell
/// here, and the sharer's text is all that says one happened.
class ShareAboutCubit extends Cubit<ShareAboutState> {
  final CryptoRepository _crypto;
  final ShareAboutKeyFor _keyFor;
  final Duration retryEvery;

  ShareAboutCubit({
    required CryptoRepository crypto,
    required ShareAboutKeyFor keyFor,
    this.retryEvery = const Duration(seconds: 60),
  }) : _crypto = crypto,
       _keyFor = keyFor,
       super(const ShareAboutState());

  /// The text last offered for each user, opened or not. Whatever is offered
  /// again unchanged is not opened again.
  final Map<String, String> _offered = {};

  /// Offers that found no key, by user, for [retryMissed].
  final Map<String, ShareAboutOffer> _missed = {};
  Timer? _retry;

  Map<String, ShareAboutOffer> _call = const {};
  Map<String, ShareAboutOffer> _list = const {};

  StreamSubscription<Map<String, ShareAboutOffer>>? _callSub;
  StreamSubscription<Map<String, ShareAboutOffer>>? _listSub;

  /// Follow [offers], what the call's participants carry, from [initial].
  void watchCall(
    Stream<Map<String, ShareAboutOffer>> offers, {
    Map<String, ShareAboutOffer> initial = const {},
  }) {
    unawaited(fromCall(initial));
    _callSub = offers.listen((now) => unawaited(fromCall(now)));
  }

  /// Follow [offers], what the voice list's broadcasts carry, from [initial].
  void watchList(
    Stream<Map<String, ShareAboutOffer>> offers, {
    Map<String, ShareAboutOffer> initial = const {},
  }) {
    unawaited(fromList(initial));
    _listSub = offers.listen((now) => unawaited(fromList(now)));
  }

  /// What the call's participants carry now, by user.
  Future<void> fromCall(Map<String, ShareAboutOffer> offers) async {
    if (mapEquals(offers, _call)) return;
    _call = offers;
    return _reconcile();
  }

  /// What the voice list's broadcasts carry now, by user.
  Future<void> fromList(Map<String, ShareAboutOffer> offers) async {
    if (mapEquals(offers, _list)) return;
    _list = offers;
    return _reconcile();
  }

  /// An empty text is the call saying a person in it shares nothing
  /// (`ShareAboutOffers.ofCall`), which the list cannot overrule.
  Future<void> _reconcile() async {
    final offers = {
      for (final MapEntry(key: userId, value: offer) in {
        ..._list,
        ..._call,
      }.entries)
        if (offer.sealed.isNotEmpty) userId: offer,
    };
    for (final userId in [..._offered.keys]) {
      if (!offers.containsKey(userId)) forget(userId);
    }
    await Future.wait([
      for (final MapEntry(key: userId, value: offer) in offers.entries)
        this.offer(
          channelId: offer.channelId,
          userId: userId,
          sealed: offer.sealed,
        ),
    ]);
  }

  /// [sealed], [userId]'s share text in [channelId]. A text already offered
  /// for them is ignored, whether it opened or not.
  Future<void> offer({
    required String channelId,
    required String userId,
    required String sealed,
  }) async {
    if (isClosed || _offered[userId] == sealed) return;
    _offered[userId] = sealed;
    _missed.remove(userId);
    await _open(channelId: channelId, userId: userId, sealed: sealed);
  }

  /// [userId] has no share any more, or is gone.
  void forget(String userId) {
    _offered.remove(userId);
    _missed.remove(userId);
    _set(userId, null);
    _timeRetries();
  }

  /// Try again each text that found no key.
  Future<void> retryMissed() async {
    final missed = {..._missed};
    _missed.clear();
    await Future.wait([
      for (final MapEntry(key: userId, value: offer) in missed.entries)
        _open(channelId: offer.channelId, userId: userId, sealed: offer.sealed),
    ]);
    _timeRetries();
  }

  Future<void> _open({
    required String channelId,
    required String userId,
    required String sealed,
  }) async {
    final version = ShareAboutSeal.versionOf(sealed);
    Uint8List? key;
    try {
      key = version == null ? null : await _keyFor(channelId, version);
    } catch (e) {
      // A failed read is a key not had yet: tried again with the rest.
      HelperMethods.printDebug('ShareAbout: key read failed: $e');
    }
    // Replaced or forgotten while the key was fetched.
    if (isClosed || _offered[userId] != sealed) return;
    if (version != null && key == null) {
      HelperMethods.printDebug('ShareAbout: no key yet for version $version');
      _missed[userId] = (channelId: channelId, sealed: sealed);
      // The share has moved on to something this device cannot read yet:
      // what it said before is no longer what it shows.
      _set(userId, null);
      _timeRetries();
      return;
    }
    final about = key == null
        ? null
        : await ShareAboutSeal.openFor(
            _crypto,
            sealed: sealed,
            userId: userId,
            keyFor: (v) => v == version ? key : null,
          );
    if (isClosed || _offered[userId] != sealed) return;
    // Says only whether it opened: never what it says, nor whose it is.
    HelperMethods.printDebug(
      about == null
          ? 'ShareAbout: a description did not open'
          : 'ShareAbout: opened one',
    );
    _set(userId, about);
  }

  void _set(String userId, ShareAbout? about) {
    if (isClosed || state.byUser[userId] == about) return;
    final byUser = {...state.byUser};
    if (about == null) {
      byUser.remove(userId);
    } else {
      byUser[userId] = about;
    }
    emit(ShareAboutState(byUser: byUser));
  }

  void _timeRetries() {
    if (_missed.isEmpty) {
      _retry?.cancel();
      _retry = null;
    } else {
      _retry ??= Timer.periodic(retryEvery, (_) => unawaited(retryMissed()));
    }
  }

  @override
  Future<void> close() {
    _retry?.cancel();
    unawaited(_callSub?.cancel());
    unawaited(_listSub?.cancel());
    return super.close();
  }
}
