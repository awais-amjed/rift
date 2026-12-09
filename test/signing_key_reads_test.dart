import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/signing_key_reads.dart';

/// Members' sign-in keys, read once each and read again after a failure: a
/// signed `here` or game waits on its sender's key (signed presence).
void main() {
  late List<List<String>> reads;
  late Map<String, String> held;

  setUp(() {
    reads = [];
    held = {};
  });

  SigningKeyReads keyReads(
    Future<Map<String, String>?> Function(List<String> ids) answer,
  ) => SigningKeyReads(
    read: (ids) {
      reads.add(ids);
      return answer(ids);
    },
    held: () => held,
    onFound: (found) => held = {...held, ...found},
    retryAfter: const [Duration(milliseconds: 1)],
  );

  test('an id already being read is not read again', () async {
    final answer = Completer<Map<String, String>?>();
    final keys = keyReads((_) => answer.future);
    unawaited(keys.want(['a']));
    unawaited(keys.want(['a', 'b']));
    answer.complete({'a': 'ka', 'b': 'kb'});
    await pumpEventQueue();
    expect(reads, [
      ['a'],
      ['b'],
    ]);
    keys.dispose();
  });

  test('an id whose key is held is not read', () async {
    held = {'a': 'ka'};
    final keys = keyReads((_) async => const {});
    await keys.want(['a']);
    expect(reads, isEmpty);
    keys.dispose();
  });

  test('a failed read is tried again by itself', () async {
    var calls = 0;
    final keys = keyReads((_) async => ++calls == 1 ? null : {'a': 'ka'});
    await keys.want(['a']);
    expect(held, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(held, {'a': 'ka'});
    expect(reads, [
      ['a'],
      ['a'],
    ]);
    keys.dispose();
  });

  test('nothing is tried again once disposed', () async {
    final keys = keyReads((_) async => null);
    await keys.want(['a']);
    keys.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(reads, hasLength(1));
  });
}
