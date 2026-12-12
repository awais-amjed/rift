import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/services/byte_format.dart';
import '../../../../../../logic/services/search/search_index.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/confirm_dialog.dart';
import '../../../../../common/setting_row.dart';

/// The space search takes now and what it holds, and the button that
/// empties it. The background download then fills it again to the level.
class SearchClearRow extends StatelessWidget {
  final SearchStats stats;
  final Future<void> Function() onClear;

  const SearchClearRow({super.key, required this.stats, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return SettingRow(
      title: humanSize(stats.bytes),
      description: _held,
      control: AppButton(
        label: 'Clear…',
        variant: AppButtonVariant.secondary,
        onPressed: () => _confirm(context),
      ),
    );
  }

  String get _held {
    final n = NumberFormat.decimalPattern();
    final messages = stats.messages;
    final conversations = stats.conversations;
    return '${n.format(messages)} ${messages == 1 ? 'message' : 'messages'} '
        'from ${n.format(conversations)} '
        '${conversations == 1 ? 'channel or DM' : 'channels and DMs'}. '
        'It fills up in the background.';
  }

  Future<void> _confirm(BuildContext context) async {
    final yes = await showConfirmDialog(
      context: context,
      title: 'Clear search history?',
      message:
          'Search starts again empty on this device, and fills back up in '
          'the background. Your messages are not touched.',
      confirmLabel: 'Clear',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
    );
    if (yes) await onClear();
  }
}
