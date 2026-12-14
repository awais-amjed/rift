import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../common/app_button.dart';
import '../../../../../common/app_button_height.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'central_account_card.dart';
import 'widgets/account_facts.dart';

/// Your own Rift account, at the top of the Friends page: the handle people
/// type to add you, with a way to copy it or pass it on, and the few facts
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

enum _Copied { handle, invite }

class _CentralAccountBannerState extends State<CentralAccountBanner> {
  _Copied? _copied;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  Future<void> _copy(_Copied what) async {
    final text = what == _Copied.handle
        ? widget.handle
        : CentralAccountCard.invite(widget.handle);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = what);
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final copyHandle = AppButtonHeight(
      height: K.compactControlHeight,
      child: AppButton(
        label: _copied == _Copied.handle ? 'Copied' : 'Copy',
        variant: AppButtonVariant.secondary,
        icon: Icon(
          _copied == _Copied.handle ? Icons.check_rounded : Icons.copy_rounded,
          size: K.iconInline,
          color: theme.textSecondary,
        ),
        onPressed: () => _copy(_Copied.handle),
      ),
    );
    final identity = Row(
      spacing: 14,
      children: [
        SquircleAvatar(name: widget.handle, seed: widget.accountId, size: 48),
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '@${widget.handle}',
                style: AppText.mnemonic.copyWith(color: theme.textPrimary),
              ),
              copyHandle,
            ],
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
          final share = AppButton(
            label: _copied == _Copied.invite ? 'Copied' : 'Share my handle',
            icon: Icon(
              _copied == _Copied.invite
                  ? Icons.check_rounded
                  : Icons.person_add_alt_1_outlined,
              size: K.iconInline,
              color: theme.onPrimary,
            ),
            expanded: !wide,
            onPressed: () => _copy(_Copied.invite),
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
                    share,
                    change,
                  ],
                )
              else ...[
                identity,
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: share),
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
