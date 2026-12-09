import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/here_outbox.dart';
import 'package:rift/logic/services/here_trust.dart';
import 'package:rift/logic/services/voice_locations.dart';
import 'package:rift_crypto/rift_crypto.dart';

/// Which voice places a member's `here` may move (signed presence,
/// `WIRE.md` §9).
void main() {
  const serverId = 'srv';
  final crypto = CryptoRepository();
  final now = DateTime.utc(2026, 12, 9, 12).millisecondsSinceEpoch;
  late ServerIdentity alice;
  late ServerIdentity mallory;

  setUpAll(() async {
    alice = await crypto.deriveServerIdentity(
      masterSeed: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      host: 'h',
      serverId: serverId,
    );
    mallory = await crypto.deriveServerIdentity(
      masterSeed: Uint8List.fromList(List.generate(32, (i) => 99 - i)),
      host: 'h',
      serverId: serverId,
    );
  });

  Future<HereDelta> signed({
    String? channelId = 'c',
    int? at,
    ServerIdentity? by,
    String? about,
  }) async {
    final t = at ?? now;
    final sig = await crypto.signClaim(
      ClaimSignature.here(
        serverId: serverId,
        userId: 'a',
        at: t,
        channelId: channelId,
        sharing: about != null,
        about: about,
      ),
      (by ?? alice).keyPair,
    );
    return (
      userId: 'a',
      channelId: channelId,
      sharing: about != null,
      about: about,
      at: t,
      sig: sig,
    );
  }

  const unsigned = (
    userId: 'a',
    channelId: 'c',
    sharing: true,
    about: 'sealed',
    at: null,
    sig: null,
  );

  Future<HereVerdict> judge(
    HereDelta delta, {
    String? key = 'alice',
    int? lastAt,
    bool signedSeen = false,
    bool acceptUnsigned = true,
  }) => HereTrust.judge(
    serverId: serverId,
    delta: delta,
    key: key == 'alice' ? alice.publicKeyBase64 : key,
    lastAt: lastAt,
    signedSeen: signedSeen,
    nowMs: now,
    verify: crypto.verifyClaim,
    acceptUnsigned: acceptUnsigned,
  );

  group('judge', () {
    test('a signed here is taken', () async {
      expect(await judge(await signed(about: 'x')), HereVerdict.take);
    });

    test('a bad signature is dropped', () async {
      expect(await judge(await signed(by: mallory)), HereVerdict.drop);
    });

    test('a signed here for another channel than it says is dropped', () async {
      final real = await signed();
      final moved = (
        userId: real.userId,
        channelId: 'd',
        sharing: real.sharing,
        about: real.about,
        at: real.at,
        sig: real.sig,
      );
      expect(await judge(moved), HereVerdict.drop);
    });

    test('a here 3 minutes old is dropped', () async {
      final old = now - const Duration(minutes: 3).inMilliseconds;
      expect(await judge(await signed(at: old)), HereVerdict.drop);
    });

    test('a here 3 minutes ahead is dropped', () async {
      final ahead = now + const Duration(minutes: 3).inMilliseconds;
      expect(await judge(await signed(at: ahead)), HereVerdict.drop);
    });

    test('an older here than the last taken is dropped', () async {
      expect(
        await judge(await signed(at: now - 10), lastAt: now - 5),
        HereVerdict.drop,
      );
    });

    test('an equal time is dropped', () async {
      expect(await judge(await signed(), lastAt: now), HereVerdict.drop);
    });

    test('an unsigned here is taken without its about', () async {
      expect(await judge(unsigned, key: null), HereVerdict.takeUnsigned);
    });

    test('an unsigned here after a signed one is dropped', () async {
      expect(await judge(unsigned, signedSeen: true), HereVerdict.drop);
    });

    test('with acceptUnsigned off an unsigned here is dropped', () async {
      expect(await judge(unsigned, acceptUnsigned: false), HereVerdict.drop);
    });

    test('a signed here with no key yet waits', () async {
      expect(await judge(await signed(), key: null), HereVerdict.wait);
    });
  });

  group('inbox', () {
    HereInbox inbox(List<(HereDelta, bool)> taken) => HereInbox(
      serverId: serverId,
      verify: crypto.verifyClaim,
      nowMs: () => now,
      onTake: (delta, {required withAbout}) => taken.add((delta, withAbout)),
    );

    test('a here waits for its key', () async {
      final taken = <(HereDelta, bool)>[];
      final box = inbox(taken);
      await box.receive(await signed(channelId: 'c', at: now - 2));
      await box.receive(await signed(channelId: 'd', at: now - 1));
      expect(taken, isEmpty);
      await box.setKeys({'a': alice.publicKeyBase64});
      expect([for (final t in taken) t.$1.channelId], ['d']);
    });

    test('an unsigned here keeps the place and loses the about', () async {
      final taken = <(HereDelta, bool)>[];
      await inbox(taken).receive(unsigned);
      expect(taken.single.$2, isFalse);
    });

    test('after a signed one, unsigned ones from them are ignored', () async {
      final taken = <(HereDelta, bool)>[];
      final box = inbox(taken);
      await box.setKeys({'a': alice.publicKeyBase64});
      await box.receive(await signed());
      await box.receive(unsigned);
      expect(taken, hasLength(1));
    });

    test('two at once from one person land newest last', () async {
      final taken = <(HereDelta, bool)>[];
      final box = inbox(taken);
      await box.setKeys({'a': alice.publicKeyBase64});
      final first = await signed(channelId: 'c', at: now - 2);
      final second = await signed(channelId: 'd', at: now - 1);
      await Future.wait([box.receive(second), box.receive(first)]);
      expect(taken.last.$1.channelId, 'd');
    });
  });

  group('outbox', () {
    test('times only go up', () async {
      final sent = <Map<String, dynamic>>[];
      final box = HereOutbox(
        serverId: serverId,
        userId: 'a',
        nowMs: () => now,
        sign: (payload) => crypto.signClaim(payload, alice.keyPair),
        send: sent.add,
      );
      box.say(channelId: 'c', sharing: false, about: null);
      box.say(channelId: null, sharing: false, about: null);
      await box.idle;
      expect([for (final m in sent) m['channelId']], ['c', null]);
      expect(sent[1]['t'] as int, greaterThan(sent[0]['t'] as int));
      final delta = VoiceLocations.decode(sent[1])!;
      expect(
        await HereTrust.judge(
          serverId: serverId,
          delta: delta,
          key: alice.publicKeyBase64,
          lastAt: sent[0]['t'] as int,
          signedSeen: true,
          nowMs: now,
          verify: crypto.verifyClaim,
        ),
        HereVerdict.take,
      );
    });

    test('with nothing to sign with it goes unsigned', () async {
      final sent = <Map<String, dynamic>>[];
      final box = HereOutbox(
        serverId: serverId,
        userId: 'a',
        nowMs: () => now,
        sign: (_) async => null,
        send: sent.add,
      );
      box.say(channelId: 'c', sharing: false, about: null);
      await box.idle;
      expect(sent.single.containsKey('sig'), isFalse);
      expect(sent.single['channelId'], 'c');
    });

    test('the first time waits for the server\'s clock', () async {
      final sent = <Map<String, dynamic>>[];
      final clock = Completer<void>();
      var nowMs = now + const Duration(hours: 5).inMilliseconds;
      final box = HereOutbox(
        serverId: serverId,
        userId: 'a',
        nowMs: () => nowMs,
        ready: () => clock.future,
        sign: (payload) => crypto.signClaim(payload, alice.keyPair),
        send: sent.add,
      );
      box.say(channelId: 'c', sharing: false, about: null);
      await pumpEventQueue();
      expect(sent, isEmpty);
      nowMs = now;
      clock.complete();
      await box.idle;
      expect(sent.single['t'], now);
    });

    test('a time far ahead of the clock starts again from now', () async {
      final sent = <Map<String, dynamic>>[];
      var nowMs = now + const Duration(hours: 5).inMilliseconds;
      final box = HereOutbox(
        serverId: serverId,
        userId: 'a',
        nowMs: () => nowMs,
        sign: (payload) => crypto.signClaim(payload, alice.keyPair),
        send: sent.add,
      );
      box.say(channelId: 'c', sharing: false, about: null);
      await box.idle;
      // The clock is put right: no reader took the one five hours ahead.
      nowMs = now;
      box.say(channelId: null, sharing: false, about: null);
      await box.idle;
      expect(sent.last['t'], now);
    });

    test('a time a little ahead still only goes up', () async {
      final sent = <Map<String, dynamic>>[];
      var nowMs = now + 1000;
      final box = HereOutbox(
        serverId: serverId,
        userId: 'a',
        nowMs: () => nowMs,
        sign: (payload) => crypto.signClaim(payload, alice.keyPair),
        send: sent.add,
      );
      box.say(channelId: 'c', sharing: false, about: null);
      await box.idle;
      nowMs = now;
      box.say(channelId: null, sharing: false, about: null);
      await box.idle;
      expect(sent.last['t'], now + 1001);
    });
  });

  group('holding for a key', () {
    late int nowMs;
    late List<(HereDelta, bool)> taken;
    HereInbox inbox({HereMemory? memory}) => HereInbox(
      serverId: serverId,
      verify: crypto.verifyClaim,
      nowMs: () => nowMs,
      memory: memory,
      onTake: (delta, {required withAbout}) => taken.add((delta, withAbout)),
    );

    setUp(() {
      nowMs = now;
      taken = [];
    });

    test(
      'a held here is judged by when it came, not when its key did',
      () async {
        final box = inbox();
        await box.receive(await signed(channelId: 'c', at: now));
        nowMs = now + const Duration(minutes: 3).inMilliseconds;
        await box.setKeys({'a': alice.publicKeyBase64});
        expect([for (final t in taken) t.$1.channelId], ['c']);
      },
    );

    test('a forged later here does not push out the real one', () async {
      final box = inbox();
      await box.receive(await signed(channelId: 'c', at: now - 1));
      final ahead = now + const Duration(seconds: 90).inMilliseconds;
      await box.receive(await signed(channelId: 'd', at: ahead, by: mallory));
      await box.setKeys({'a': alice.publicKeyBase64});
      expect([for (final t in taken) t.$1.channelId], ['c']);
    });

    test('a here held five minutes is let go', () async {
      final box = inbox();
      await box.receive(await signed(channelId: 'c', at: now));
      nowMs = now + const Duration(minutes: 5, seconds: 1).inMilliseconds;
      await box.setKeys({'a': alice.publicKeyBase64});
      expect(taken, isEmpty);
    });

    test('only a few are held for one sender', () async {
      final box = inbox();
      for (var i = 0; i < 10; i++) {
        await box.receive(await signed(channelId: 'c$i', at: now - 10 + i));
      }
      expect(box.heldFor('a'), HereInbox.heldPerSender);
      await box.setKeys({'a': alice.publicKeyBase64});
      expect(taken.last.$1.channelId, 'c9');
    });
  });

  group('memory across a rebuild', () {
    test('a new inbox on the same memory still refuses an unsigned one '
        'and a replay', () async {
      final taken = <(HereDelta, bool)>[];
      final memory = HereMemory();
      HereInbox inbox() => HereInbox(
        serverId: serverId,
        verify: crypto.verifyClaim,
        nowMs: () => now,
        memory: memory,
        onTake: (delta, {required withAbout}) => taken.add((delta, withAbout)),
      );
      final first = inbox();
      await first.setKeys({'a': alice.publicKeyBase64});
      final real = await signed(channelId: null, at: now);
      await first.receive(real);
      final second = inbox();
      await second.setKeys({'a': alice.publicKeyBase64});
      await second.receive(unsigned);
      await second.receive(real);
      expect(taken, hasLength(1));
    });
  });
}
