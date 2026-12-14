import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../common/squircle_avatar.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'show_central_account.dart';

/// Your Rift account, at the foot of the Rift DMs column: who you are on
/// this tier, a press away from sharing or changing it, and your handle a
/// click from the clipboard, since passing it on is the only way anybody
/// can add you.
class CentralAccountBar extends StatefulWidget {
  const CentralAccountBar({super.key});

  @override
  State<CentralAccountBar> createState() => _CentralAccountBarState();
}

class _CentralAccountBarState extends State<CentralAccountBar> {
  final _key = GlobalKey();
  bool _copied = false;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  Future<void> _copy(String handle) async {
    await Clipboard.setData(ClipboardData(text: handle));
    if (!mounted) return;
    setState(() => _copied = true);
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _open() {
    final anchor = _key.currentContext;
    if (anchor != null) unawaited(showCentralAccount(anchor));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final me = context.select<CentralDmCubit, ({String? handle, String? id})>(
      (c) => (handle: c.state.myHandle, id: c.state.myId),
    );
    final handle = me.handle;
    if (handle == null) return const SizedBox.shrink();
    final radius = BorderRadius.circular(K.radiusRow);

    return Container(
      key: _key,
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.borderPrimary)),
      ),
      child: Row(
        spacing: 2,
        children: [
          Expanded(
            child: Material(
              color: Colors.transparent,
              borderRadius: radius,
              child: InkWell(
                mouseCursor: WidgetStateMouseCursor.clickable,
                borderRadius: radius,
                hoverColor: theme.bgHover,
                onTap: _open,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 5,
                  ),
                  child: Row(
                    spacing: 9,
                    children: [
                      SquircleAvatar(name: handle, seed: me.id, size: 30),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '@$handle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.row.copyWith(
                                color: theme.textPrimary,
                              ),
                            ),
                            Text(
                              'Your Rift account',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.label.copyWith(
                                fontWeight: FontWeight.w400,
                                color: theme.textTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy your handle',
            onPressed: () => _copy(handle),
            icon: Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: K.iconInline,
              color: theme.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
