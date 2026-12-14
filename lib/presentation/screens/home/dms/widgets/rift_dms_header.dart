import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../common/squircle_avatar.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import 'account/show_central_account.dart';

/// The top of the central column, where a server's name would be: the tier's
/// name, and who you are on it.
///
/// It said "Direct messages" over your handle with a pencil beside it, which
/// read as either a setting or a stray label. Server DMs are direct messages
/// too, so the title names the tier. Signed in, the line under it is your
/// handle and the whole title opens your account: a bar for it at the foot
/// of the column sat on top of the dock, two of you one above the other.
/// Before there is a handle the line says what the tier is instead.
class RiftDmsHeader extends StatelessWidget {
  const RiftDmsHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final me = context.select<CentralDmCubit, ({String? handle, String? id})>(
      (c) => c.state.status == CentralDmStatus.ready
          ? (handle: c.state.myHandle, id: c.state.myId)
          : (handle: null, id: null),
    );
    final handle = me.handle;
    if (handle == null) return const _Plain();
    return _You(handle: handle, accountId: me.id);
  }
}

TextStyle _lineStyle(BuildContext context) => AppText.label.copyWith(
  fontWeight: FontWeight.w400,
  color: context.theme.textTertiary,
);

class _Plain extends StatelessWidget {
  const _Plain();

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 1,
        children: [
          Text(
            'Rift DMs',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.panelTitle.copyWith(color: theme.textPrimary),
          ),
          Text(
            'Private chats with friends, across every server',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _lineStyle(context),
          ),
        ],
      ),
    );
  }
}

/// Signed in: your avatar, the tier's name and your handle, opening your
/// account below it.
class _You extends StatelessWidget {
  final String handle;
  final String? accountId;

  const _You({required this.handle, required this.accountId});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: Builder(
          builder: (anchor) => InkWell(
            mouseCursor: WidgetStateMouseCursor.clickable,
            borderRadius: radius,
            hoverColor: theme.bgHover,
            onTap: () => unawaited(showCentralAccount(anchor)),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Row(
                spacing: 10,
                children: [
                  SquircleAvatar(name: handle, seed: accountId, size: 36),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: 1,
                      children: [
                        Text(
                          'Rift DMs',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.panelTitle.copyWith(
                            color: theme.textPrimary,
                          ),
                        ),
                        Text.rich(
                          TextSpan(
                            children: [
                              const TextSpan(text: 'You are '),
                              TextSpan(
                                text: '@$handle',
                                style: TextStyle(color: theme.textSecondary),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _lineStyle(context),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: K.iconInline,
                    color: theme.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
