import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../common/squircle_avatar.dart';
import '../../dms/widgets/account/show_central_account.dart';

/// Your Rift account on a phone's Rift DMs: your avatar at the end of the
/// top bar, opening the account as a sheet. A desktop has the bar at the
/// foot of the column instead (`CentralAccountBar`); a phone's foot is the
/// dock.
class HomeAccountButton extends StatelessWidget {
  const HomeAccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final me = context.select<CentralDmCubit, ({String? handle, String? id})>(
      (c) => (handle: c.state.myHandle, id: c.state.myId),
    );
    final handle = me.handle;
    if (handle == null) return const SizedBox.shrink();
    return SizedBox.square(
      dimension: K.touchTargetMin,
      child: IconButton(
        tooltip: 'Your Rift account',
        padding: EdgeInsets.zero,
        onPressed: () => unawaited(showCentralAccount(context)),
        icon: SquircleAvatar(name: handle, seed: me.id, size: 28),
      ),
    );
  }
}
