import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/services/byte_format.dart';
import '../../../../../common/device_copies_field.dart';
import '../../../../../common/limit_field.dart';
import '../../../../../common/modal_columns.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../../../../settings/widgets/section_title.dart';
import '../server_limits_controllers.dart';
import 'server_call_limits.dart';

/// The limits half of the server settings dialog.
///
/// Every field here is off by default and says so, because that is the honest
/// framing: a self-hosted server is the operator's hardware and Rift imposes
/// nothing on it. These exist so an operator who *does* want a ceiling has
/// somewhere to say it, not because the software thinks they should.
class ServerLimitsSection extends StatelessWidget {
  final ServerLimitsControllers controllers;
  final bool enabled;

  /// Bytes of attachments the server is holding right now, as of the last
  /// time its details were fetched. Shown beside the ceiling because a number
  /// to set is much easier to choose next to the number it has to clear —
  /// and the one honest answer to "is this too small?" is what is already
  /// there. Null where it is not known.
  final int? storageUsed;

  /// The largest file the machine accepts, which the attachment cap cannot
  /// pass. Null where it is not known.
  final int? maxFileBytes;

  /// A choice was made somewhere other than a text box, which the panel
  /// would not otherwise hear: it rebuilds to show it.
  final VoidCallback onChanged;

  const ServerLimitsSection({
    super.key,
    required this.controllers,
    required this.onChanged,
    this.enabled = true,
    this.storageUsed,
    this.maxFileBytes,
  });

  /// The attachment box's helper, with the most it can be when we know it.
  String get _attachmentHelper {
    const base = 'Applies to every file, image and voice note on this server.';
    final most = maxFileBytes;
    return most == null ? base : '$base Up to ${humanSize(most)}.';
  }

  /// The storage box's helper, with what is already in the bucket when we
  /// know it.
  String get _storageHelper {
    const base =
        'Across every channel and the Inbox together. Uploads are '
        'refused once it is full; the sweeps below are how it empties again.';
    final used = storageUsed;
    return used == null ? base : 'Holding ${humanSize(used)} now. $base';
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    // Two groups, not one tall list: what the server keeps costs disk and is
    // swept, what a call costs is upload and is instantaneous. They are read
    // at different times by someone thinking about different things.
    return ModalColumns(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SectionTitle(label: 'Size and history'),
            const SizedBox(height: 4),
            Text(
              'Nothing here is on unless you turn it on. Leave a box empty and '
              "there's no limit. Attachments are what fill a disk, so the two "
              'sweeps below delete their files too.',
              style: AppText.secondary.copyWith(color: themeState.textTertiary),
            ),
            const SizedBox(height: 14),
            LimitField(
              controller: controllers.maxMembers,
              label: 'Most members',
              unit: 'people',
              hint: 'No limit',
              helper:
                  'Nobody new can join past this. Bots count; people you have '
                  'banned do not.',
              enabled: enabled,
            ),
            const SizedBox(height: 16),
            LimitField(
              controller: controllers.storageMb,
              label: 'Most attachment storage',
              unit: 'MB',
              hint: 'No limit',
              helper: _storageHelper,
              enabled: enabled,
            ),
            const SizedBox(height: 16),
            LimitField(
              controller: controllers.attachmentMb,
              label: 'Max attachment size',
              unit: 'MB',
              hint: '25',
              helper: _attachmentHelper,
              enabled: enabled,
            ),
            const SizedBox(height: 16),
            LimitField(
              controller: controllers.retentionDays,
              label: 'Delete messages older than',
              unit: 'days',
              hint: 'Keep forever',
              helper:
                  'Deleted for good, nightly, along with their attachments. A '
                  'channel or the DMs can override this.',
              enabled: enabled,
            ),
            const SizedBox(height: 16),
            LimitField(
              controller: controllers.historyCap,
              label: 'Keep at most',
              unit: 'messages',
              hint: 'Keep everything',
              helper:
                  'Per channel and per conversation, oldest dropped first. '
                  'Also permanent, and also overridable.',
              enabled: enabled,
            ),
            const SizedBox(height: 16),
            DeviceCopiesField(
              value: controllers.devicesFollowRetention,
              onChanged: enabled
                  ? (follow) {
                      controllers.devicesFollowRetention = follow ?? false;
                      onChanged();
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              'Both sweeps reach the direct messages on this server as well. '
              'To give those their own numbers, right-click Inbox in '
              'the sidebar and choose Settings.',
              style: AppText.secondary.copyWith(color: themeState.textTertiary),
            ),
          ],
        ),
        ServerCallLimits(controllers: controllers, enabled: enabled),
      ],
    );
  }
}
