import 'package:material_ui/material_ui.dart';

import '../theme/app_text.dart';
import '../theme/theme_context.dart';
import 'app_dropdown.dart';

/// Whether members' devices keep their copies of messages this server's
/// retention or history cap removed, or remove them too.
///
/// Rift's own apps follow it; how far that goes is in `ARCHITECTURE.md`, and
/// deliberately not here.
///
/// On a channel the setting can also follow the server's, which is what null
/// means there: [serverValue] is given, and the extra choice names what the
/// server currently says, as the retention boxes' helpers do.
class DeviceCopiesField extends StatelessWidget {
  /// True: remove with the server. Null only on a channel, for the server's.
  final bool? value;

  /// The server's setting, given only where this can inherit it.
  final bool? serverValue;

  final ValueChanged<bool?>? onChanged;

  const DeviceCopiesField({
    super.key,
    required this.value,
    required this.onChanged,
    this.serverValue,
  });

  static const _keep = 'Keep their copies';
  static const _remove = 'Remove with the server';

  static String _label(bool follow) => follow ? _remove : _keep;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final server = serverValue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Styled as [AppTextField]'s label, since it sits among them.
        Text(
          "Members' devices".toUpperCase(),
          style: AppText.sectionLabel.copyWith(color: theme.textTertiary),
        ),
        const SizedBox(height: 7),
        AppDropdown<bool?>(
          value: value,
          options: [
            if (server != null)
              AppDropdownOption(
                value: null,
                label: 'Server default (${_label(server)})',
              ),
            const AppDropdownOption(value: false, label: _keep),
            const AppDropdownOption(value: true, label: _remove),
          ],
          onChanged: onChanged,
        ),
        const SizedBox(height: 5),
        Text(
          'What members keep of messages the rules above delete.',
          style: AppText.secondary.copyWith(color: theme.textQuaternary),
        ),
      ],
    );
  }
}
