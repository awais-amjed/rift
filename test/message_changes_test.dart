import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/channel.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/message_changes.dart';
import 'package:rift/data/classes/server_limits.dart';
import 'package:rift/presentation/screens/home/servers/server_settings/server_limits_controllers.dart';

const _url = 'https://s.test';
const _server = 'S';

MessageCacheSlot _channel(String id) => MessageCacheSlot.channel(
  supabaseUrl: _url,
  serverId: _server,
  channelId: id,
);

MessageCacheSlot _dm(String peer) => MessageCacheSlot.serverDm(
  supabaseUrl: _url,
  serverId: _server,
  peerId: peer,
);

void main() {
  group('MessageChanges', () {
    test('a server says whether its DM conversations are listed', () {
      MessageChanges parse(Map<String, dynamic> extra) =>
          MessageChanges.fromJson(
            {'now': '2026-12-11T10:00:00+00:00', ...extra},
            supabaseUrl: _url,
            serverId: _server,
          );
      expect(parse({'dms_listed': true}).dmsListed, isTrue);
      expect(parse({'dms_listed': false}).dmsListed, isFalse);
      // A server on 089 alone never says.
      expect(parse({}).dmsListed, isFalse);
    });

    test('central lists every conversation with anything left', () {
      expect(
        MessageChanges.fromCentralJson({
          'now': '2026-12-11T10:00:00+00:00',
        }).dmsListed,
        isTrue,
      );
    });

    test('a server page parses channels and DMs apart', () {
      final changes = MessageChanges.fromJson(
        {
          'now': '2026-12-11T10:00:00.123456+00:00',
          'stale': false,
          'deleted': [
            {'channel_id': 'a', 'id': 5},
            {'peer_id': 'p', 'id': 9},
          ],
          'more': true,
          'last': 41,
          'oldest': [
            {'channel_id': 'a', 'id': 3},
            {'channel_id': 'b', 'id': null},
            {'peer_id': 'p', 'id': 7},
          ],
        },
        supabaseUrl: _url,
        serverId: _server,
      );

      expect(changes.now, DateTime.utc(2026, 12, 11, 10, 0, 0, 123, 456));
      expect(changes.stale, isFalse);
      expect(changes.deleted, [
        (slot: _channel('a'), id: 5),
        (slot: _dm('p'), id: 9),
      ]);
      expect(changes.more, isTrue);
      expect(changes.last, 41);
      expect(changes.oldest, {
        _channel('a'): 3,
        _channel('b'): null,
        _dm('p'): 7,
      });
    });

    test('a central page is all DMs', () {
      final changes = MessageChanges.fromCentralJson({
        'now': '2026-12-11T10:00:00+00:00',
        'stale': true,
        'deleted': [
          {'peer_id': 'p', 'id': 2},
        ],
        'more': false,
        'last': 0,
        'oldest': [
          {'peer_id': 'p', 'id': 1},
        ],
      });
      final slot = MessageCacheSlot.centralDm(peerId: 'p');
      expect(changes.stale, isTrue);
      expect(changes.deleted, [(slot: slot, id: 2)]);
      expect(changes.oldest, {slot: 1});
    });

    test('a later page adds its deletes and keeps the first page\'s time', () {
      final first = MessageChanges.fromCentralJson({
        'now': '2026-12-11T10:00:00+00:00',
        'stale': false,
        'deleted': [
          {'peer_id': 'p', 'id': 2},
        ],
        'more': true,
        'last': 10,
        'oldest': [
          {'peer_id': 'p', 'id': 1},
        ],
      });
      final second = MessageChanges.fromCentralJson({
        'now': '2026-12-11T10:00:05+00:00',
        'stale': false,
        'deleted': [
          {'peer_id': 'q', 'id': 3},
        ],
        'more': false,
        'last': 11,
        'oldest': <Object>[],
      });
      final both = first.followedBy(second);
      expect(both.now, first.now);
      expect(both.deleted.map((d) => d.id), [2, 3]);
      expect(both.oldest, first.oldest);
      expect(both.more, isFalse);
      expect(both.last, 11);
    });
  });

  group('devices follow retention', () {
    test('a server says so in its details, off by default', () {
      expect(ServerLimits.defaults.devicesFollowRetention, isFalse);
      final limits = ServerLimits.fromJson({'devices_follow_retention': true});
      expect(limits.devicesFollowRetention, isTrue);
      expect(limits.toJson()['devices_follow_retention'], isTrue);
      expect(limits, isNot(ServerLimits.defaults));
    });

    test('saving the server limits keeps it', () {
      final fields = ServerLimitsControllers()
        ..seed(const ServerLimits(devicesFollowRetention: true));
      final read = fields.read(maxFileBytes: 1 << 30);
      fields.dispose();
      expect(read.error, isNull);
      expect(read.limits!.devicesFollowRetention, isTrue);
    });

    test('a channel inherits with null, and overrides with a value', () {
      final inherits = Channel.fromJson({'id': 'a', 'name': 'a'});
      expect(inherits.devicesFollowRetention, isNull);
      final overrides = Channel.fromJson({
        'id': 'a',
        'name': 'a',
        'devices_follow_retention': false,
      });
      expect(overrides.devicesFollowRetention, isFalse);
      expect(overrides.toJson()['devices_follow_retention'], isFalse);
      expect(overrides, isNot(inherits));
    });
  });
}
