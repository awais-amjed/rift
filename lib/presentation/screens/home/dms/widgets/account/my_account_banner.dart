import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../change_handle_dialog.dart';
import 'central_account_banner.dart';

/// Your account over the Friends page, drawn from `CentralDmCubit`.
///
/// It selects its own slice, messages left among it, so a message sent
/// redraws this box and not the page under it. Nothing while there is no
/// handle yet: the column's handle panel is where one is claimed.
class MyAccountBanner extends StatelessWidget {
  const MyAccountBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final me = context
        .select<
          CentralDmCubit,
          ({
            String? handle,
            String? id,
            DateTime? since,
            int? remaining,
            int? quota,
          })
        >(
          (c) => (
            handle: c.state.myHandle,
            id: c.state.myId,
            since: c.state.mySince,
            remaining: c.state.remaining,
            quota: c.state.quota,
          ),
        );
    final handle = me.handle;
    if (handle == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: CentralAccountBanner(
        handle: handle,
        accountId: me.id,
        since: me.since,
        remaining: me.remaining,
        quota: me.quota,
        onChangeHandle: () => showChangeHandle(context, handle),
      ),
    );
  }
}
