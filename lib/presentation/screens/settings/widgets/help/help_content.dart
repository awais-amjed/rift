import 'package:material_ui/material_ui.dart';

import '../../../../../logic/helper_methods.dart';
import '../../../../../logic/services/app_log.dart';
import '../../../../../logic/services/host_platform.dart';
import '../../../../../logic/services/open_link.dart';
import '../../../../common/app_button.dart';
import '../../../../common/setting_row.dart';
import '../section_title.dart';
import 'show_bug_report.dart';

/// Settings' Help tab: sending a bug report, and on a desktop, the logs
/// folder for someone sending them by hand.
class HelpContent extends StatelessWidget {
  const HelpContent({super.key});

  @override
  Widget build(BuildContext context) {
    final logs = AppLog.directory;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle(label: 'Bug reports'),
        const SizedBox(height: 12),
        SettingRow(
          title: 'Report a bug',
          description: 'For when something went wrong. Your logs go with it.',
          control: AppButton(
            label: 'Report…',
            variant: AppButtonVariant.secondary,
            onPressed: () => showBugReport(context),
          ),
        ),
        if (HostPlatform.isDesktop && logs != null) ...[
          const SizedBox(height: 12),
          SettingRow(
            title: 'Logs',
            description: 'Kept on this device, for the last ten sessions.',
            control: AppButton(
              label: 'Open folder',
              variant: AppButtonVariant.secondary,
              onPressed: () async {
                if (!await openOwnFolder(logs.path)) {
                  HelperMethods.showError(error: 'Could not open ${logs.path}');
                }
              },
            ),
          ),
        ],
      ],
    );
  }
}
