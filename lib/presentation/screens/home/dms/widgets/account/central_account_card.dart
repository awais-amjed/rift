import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'widgets/account_facts.dart';
import 'widgets/copy_handle_button.dart';
import 'widgets/messages_left.dart';

/// Your own Rift account: the handle people type to add you, a way to copy
/// it or change it, and the few facts central keeps about the account.
///
/// A phone's, opened as a sheet from the account button on its Home; a
/// desktop's Friends page carries the wider [CentralAccountBanner]. The
/// handle is the whole identity: central
/// keeps no display name, so nothing a stranger reads beside a request can
/// pretend to be somebody else.
class CentralAccountCard extends StatelessWidget {
  final String handle;

  /// The account's id, which picks the avatar's colours, as it does for
  /// everybody who sees you.
  final String? accountId;

  final DateTime? since;
  final int? remaining;
  final int? quota;
  final VoidCallback onChangeHandle;

  /// Opens the settings that hold the account, sign-in and backup. Null
  /// leaves the link out.
  final VoidCallback? onOpenSettings;

  const CentralAccountCard({
    super.key,
    required this.handle,
    required this.onChangeHandle,
    this.accountId,
    this.since,
    this.remaining,
    this.quota,
    this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final since = this.since;
    final remaining = this.remaining;
    final quota = this.quota;
    final quiet = AppText.secondary.copyWith(color: theme.textTertiary);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Row(
          spacing: 12,
          children: [
            SquircleAvatar(name: handle, seed: accountId, size: 40),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    '@$handle',
                    style: AppText.mnemonic.copyWith(color: theme.textPrimary),
                  ),
                  if (since != null)
                    Text(AccountFacts.sinceLine(since), style: quiet),
                ],
              ),
            ),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(child: CopyHandleButton(handle: handle, expanded: true)),
            Expanded(
              child: AppButton(
                label: 'Change handle',
                variant: AppButtonVariant.secondary,
                expanded: true,
                onPressed: onChangeHandle,
              ),
            ),
          ],
        ),
        if (remaining != null && quota != null)
          MessagesLeft(remaining: remaining, quota: quota),
        Text(
          'Only people who type your handle exactly can add you.',
          style: quiet,
        ),
        if (onOpenSettings != null) ...[
          Divider(height: 1, color: theme.borderPrimary),
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              mouseCursor: WidgetStateMouseCursor.clickable,
              borderRadius: BorderRadius.circular(K.radiusRow),
              onTap: onOpenSettings,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                child: Text(
                  'Account & backup settings',
                  style: AppText.secondaryStrong.copyWith(
                    color: theme.accentBright,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
