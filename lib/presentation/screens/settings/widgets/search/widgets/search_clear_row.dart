import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/services/byte_format.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/confirm_dialog.dart';
import '../../../../../common/setting_row.dart';

/// The space search takes now, and the button that empties it. The
/// background download then fills it again to the level.
class SearchClearRow extends StatelessWidget {
  final int bytes;
  final Future<void> Function() onClear;

  const SearchClearRow({super.key, required this.bytes, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return SettingRow(
      title: 'Search history',
      description: '${humanSize(bytes)} on this device.',
      control: AppButton(
        label: 'Clear…',
        variant: AppButtonVariant.secondary,
        onPressed: () => _confirm(context),
      ),
    );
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
