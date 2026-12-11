import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/server_limits.dart';
import 'package:rift/data/repositories/channel_update_patch.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/device_copies_field.dart';
import 'package:rift/presentation/screens/home/servers/server_settings/server_limits_controllers.dart';

/// The owner's choice of whether members' devices keep copies of messages the
/// server's retention removed: in Manage server, and per channel.

Widget _themed(Widget child) => MaterialApp(
  theme: ThemeData(extensions: [ThemeState()]),
  home: Scaffold(
    body: Center(child: SizedBox(width: 400, child: child)),
  ),
);

class _Picker extends StatefulWidget {
  final bool? initial;
  final bool inherit;
  final bool serverValue;
  final ValueChanged<bool?> picked;

  const _Picker({
    required this.initial,
    required this.inherit,
    required this.serverValue,
    required this.picked,
  });

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late bool? value = widget.initial;

  @override
  Widget build(BuildContext context) => DeviceCopiesField(
    value: value,
    serverValue: widget.inherit ? widget.serverValue : null,
    onChanged: (next) {
      setState(() => value = next);
      widget.picked(next);
    },
  );
}

void main() {
  group('the server setting', () {
    test('a choice made in the dialog is what gets saved', () {
      final fields = ServerLimitsControllers()
        ..seed(const ServerLimits())
        ..devicesFollowRetention = true;
      final read = fields.read(maxFileBytes: 1 << 30);
      fields.dispose();
      expect(read.limits!.devicesFollowRetention, isTrue);
    });

    test('the dialog shows what the server says', () {
      final fields = ServerLimitsControllers()
        ..seed(const ServerLimits(devicesFollowRetention: true));
      expect(fields.devicesFollowRetention, isTrue);
      fields.dispose();
    });

    testWidgets('offers keep and remove', (tester) async {
      bool? got;
      await tester.pumpWidget(
        _themed(
          _Picker(
            initial: false,
            inherit: false,
            serverValue: false,
            picked: (v) => got = v,
          ),
        ),
      );
      expect(find.text("MEMBERS' DEVICES"), findsOneWidget);
      await tester.tap(find.text('Keep their copies'));
      await tester.pumpAndSettle();
      expect(find.text('Server default'), findsNothing);
      expect(find.textContaining('Server default'), findsNothing);

      await tester.tap(find.text('Remove with the server').last);
      await tester.pumpAndSettle();
      expect(got, isTrue);
      expect(find.text('Remove with the server'), findsOneWidget);
    });
  });

  group('a channel', () {
    testWidgets('can follow the server, and says what that is', (tester) async {
      bool? got = false;
      await tester.pumpWidget(
        _themed(
          _Picker(
            initial: false,
            inherit: true,
            serverValue: true,
            picked: (v) => got = v,
          ),
        ),
      );
      await tester.tap(find.text('Keep their copies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server default (Remove with the server)'));
      await tester.pumpAndSettle();
      expect(got, isNull);
      expect(
        find.text('Server default (Remove with the server)'),
        findsOneWidget,
      );
    });

    test('a change is sent; following the server again writes null', () {
      expect(ChannelUpdatePatch.of(devicesFollowRetention: true), {
        'devices_follow_retention': true,
      });
      expect(ChannelUpdatePatch.of(clearDevicesFollowRetention: true), {
        'devices_follow_retention': null,
      });
    });

    test('left alone, it is not sent, so an older server still saves', () {
      final patch = ChannelUpdatePatch.of(name: 'general');
      expect(patch, {'name': 'general'});
      expect(patch.containsKey('devices_follow_retention'), isFalse);
    });

    test('the other fields keep their three values', () {
      expect(
        ChannelUpdatePatch.of(
          retentionDays: 3,
          clearHistoryCap: true,
          clearLivekitNodeId: true,
        ),
        {'retention_days': 3, 'history_cap': null, 'livekit_node_id': null},
      );
    });
  });
}
