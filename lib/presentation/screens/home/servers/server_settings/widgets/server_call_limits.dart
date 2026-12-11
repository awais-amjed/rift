import 'package:material_ui/material_ui.dart';

import '../../../../../common/limit_field.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../../../settings/widgets/section_title.dart';
import '../server_limits_controllers.dart';

/// The second column of the server's limits: what a call may cost, and the
/// one limit that is on out of the box.
class ServerCallLimits extends StatelessWidget {
  final ServerLimitsControllers controllers;
  final bool enabled;

  const ServerCallLimits({
    super.key,
    required this.controllers,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionTitle(label: 'Calls'),
        const SizedBox(height: 4),
        Text(
          'Calls cost upload, not disk, and the cost is the number talking '
          'times the number listening — so it grows faster than the call '
          'does. Muted microphones are free.',
          style: AppText.secondary.copyWith(color: themeState.textTertiary),
        ),
        const SizedBox(height: 14),
        LimitField(
          controller: controllers.voiceParticipants,
          label: 'Most people in one call',
          unit: 'people',
          hint: 'No limit',
          helper:
              'Anyone past this is told the call is full. Screen shares '
              "don't count against it — they belong to somebody already "
              'in.',
          enabled: enabled,
        ),
        const SizedBox(height: 16),
        LimitField(
          controller: controllers.shareMbps,
          label: 'Most a screen share may use',
          unit: 'Mbps',
          hint: "The sharer's setting",
          helper:
              'A share goes out at full quality to every watcher, so one '
              'person at 10 Mbps costs 10 Mbps for each of them.',
          enabled: enabled,
        ),
        const SizedBox(height: 24),
        // Its own heading because it is the one limit that is on out of
        // the box, and the text above both groups says nothing is.
        const SectionTitle(label: 'Direct messages'),
        const SizedBox(height: 4),
        Text(
          "On by default, so a newcomer can't message the whole member "
          'list. Leave it empty for no limit.',
          style: AppText.secondary.copyWith(color: themeState.textTertiary),
        ),
        const SizedBox(height: 14),
        LimitField(
          controller: controllers.dmOpenings,
          label: 'New conversations per member',
          unit: 'per hour',
          hint: 'No limit',
          helper:
              'How many people one member can start a DM with in an '
              'hour. Replies and existing conversations never count, and '
              'admins aren\'t limited.',
          enabled: enabled,
        ),
      ],
    );
  }
}
