import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'widgets/messages_left.dart';

/// Your own Rift account: the handle people type to add you, a way to pass
/// it on or change it, and the few facts central keeps about the account.
///
/// Opened from the account bar at the foot of the Rift DMs column, or a
/// phone's account button, rather than sitting on the friends page, where it
/// read as the page's subject. The handle is the whole identity: central
/// keeps no display name, so nothing a stranger reads beside a request can
/// pretend to be somebody else.
class CentralAccountCard extends StatefulWidget {
  /// The width the popover asks for.
  static const double width = 300;

  /// The line Share my handle copies, to paste into another app.
  static String invite(String handle) => 'Add me on Rift: @$handle';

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
  State<CentralAccountCard> createState() => _CentralAccountCardState();
}

class _CentralAccountCardState extends State<CentralAccountCard> {
  bool _copied = false;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  Future<void> _share() async {
    await Clipboard.setData(
      ClipboardData(text: CentralAccountCard.invite(widget.handle)),
    );
    if (!mounted) return;
    setState(() => _copied = true);
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final since = widget.since;
    final remaining = widget.remaining;
    final quota = widget.quota;
    final quiet = AppText.secondary.copyWith(color: theme.textTertiary);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Row(
          spacing: 12,
          children: [
            SquircleAvatar(
              name: widget.handle,
              seed: widget.accountId,
              size: 40,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    '@${widget.handle}',
                    style: AppText.mnemonic.copyWith(color: theme.textPrimary),
                  ),
                  if (since != null)
                    Text(
                      'Rift account since ${DateFormat('MMM y').format(since)}',
                      style: quiet,
                    ),
                ],
              ),
            ),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: AppButton(
                label: _copied ? 'Copied' : 'Share my handle',
                icon: Icon(
                  _copied
                      ? Icons.check_rounded
                      : Icons.person_add_alt_1_outlined,
                  size: K.iconInline,
                  color: theme.onPrimary,
                ),
                expanded: true,
                onPressed: _share,
              ),
            ),
            Expanded(
              child: AppButton(
                label: 'Change handle',
                variant: AppButtonVariant.secondary,
                expanded: true,
                onPressed: widget.onChangeHandle,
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
        if (widget.onOpenSettings != null) ...[
          Divider(height: 1, color: theme.borderPrimary),
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              mouseCursor: WidgetStateMouseCursor.clickable,
              borderRadius: BorderRadius.circular(K.radiusRow),
              onTap: widget.onOpenSettings,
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
