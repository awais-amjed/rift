import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'widgets/account_facts.dart';

/// Your own Rift account, at the top of the Friends page: the handle people
/// type to add you, a Copy for it and a way to change it, and the facts
/// central keeps about the account.
///
/// Tried as a bar at the foot of the Rift DMs column and as the column's
/// title (Dec 14): at the foot it sat on the dock, two of you one above the
/// other, and the owner preferred it here, where adding people happens. A
/// phone has the narrower [CentralAccountCard] instead, from its Home.
///
/// The handle is the whole identity here: central keeps no display name, so
/// nothing a stranger reads beside a request can pretend to be somebody else.
class CentralAccountBanner extends StatefulWidget {
  /// Below this width the buttons go under the handle.
  static const double wideFrom = 480;

  final String handle;

  /// The account's id, which picks the avatar's colours, as it does for
  /// everybody who sees you.
  final String? accountId;

  final DateTime? since;
  final int? remaining;
  final int? quota;
  final VoidCallback onChangeHandle;

  const CentralAccountBanner({
    super.key,
    required this.handle,
    required this.onChangeHandle,
    this.accountId,
    this.since,
    this.remaining,
    this.quota,
  });

  @override
  State<CentralAccountBanner> createState() => _CentralAccountBannerState();
}

class _CentralAccountBannerState extends State<CentralAccountBanner> {
  bool _copied = false;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  /// The bare handle, which is what anybody types to add you.
  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.handle));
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
    final identity = Row(
      spacing: 14,
      children: [
        SquircleAvatar(name: widget.handle, seed: widget.accountId, size: 48),
        Expanded(
          child: Text(
            '@${widget.handle}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.mnemonic.copyWith(color: theme.textPrimary),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: BoxDecoration(
        color: theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusCard),
        border: Border.all(color: theme.borderPrimary),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= CentralAccountBanner.wideFrom;
          // The account's one job is being passed on, so its copy is the
          // accent button.
          final copy = AppButton(
            label: _copied ? 'Copied' : 'Copy handle',
            icon: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: K.iconInline,
              color: theme.onPrimary,
            ),
            expanded: !wide,
            onPressed: _copy,
          );
          final change = AppButton(
            label: 'Change handle',
            variant: AppButtonVariant.secondary,
            expanded: !wide,
            onPressed: widget.onChangeHandle,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (wide)
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: identity),
                    copy,
                    change,
                  ],
                )
              else ...[
                identity,
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: copy),
                    Expanded(child: change),
                  ],
                ),
              ],
              Divider(height: 1, color: theme.borderPrimary),
              AccountFacts(
                since: widget.since,
                remaining: widget.remaining,
                quota: widget.quota,
              ),
            ],
          );
        },
      ),
    );
  }
}
