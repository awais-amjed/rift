import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../common/app_sheet.dart';
import '../../../../../routing/app_routes.dart';
import '../../../../settings/widgets/settings_tab.dart';
import '../change_handle_dialog.dart';
import 'central_account_card.dart';

/// Your Rift account as a sheet, from a phone's Home ([anchor]). A desktop
/// shows it on the Friends page instead (`CentralAccountBanner`).
///
/// What the card offers that leads elsewhere — changing the handle, the
/// settings — closes it first and goes on from [anchor], which outlives it.
Future<void> showCentralAccount(BuildContext anchor) {
  void leaveThen(BuildContext card, void Function() next) {
    Navigator.of(card).pop();
    if (anchor.mounted) next();
  }

  return showAppSheet<void>(
    anchor,
    _LiveCard(
      onChangeHandle: (card, handle) =>
          leaveThen(card, () => showChangeHandle(anchor, handle)),
      onOpenSettings: (card) => leaveThen(
        card,
        () => anchor.push(
          AppRoutes.settings,
          extra: const SettingsTarget(SettingsTab.backup),
        ),
      ),
    ),
  );
}

/// The card, kept up to date while it is open: the messages left go down as
/// you send, and a changed handle shows at once.
class _LiveCard extends StatelessWidget {
  final void Function(BuildContext card, String handle) onChangeHandle;
  final void Function(BuildContext card) onOpenSettings;

  const _LiveCard({required this.onChangeHandle, required this.onOpenSettings});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<CentralDmCubit>().state;
    final handle = state.myHandle;
    if (handle == null) return const SizedBox.shrink();
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: CentralAccountCard(
          handle: handle,
          accountId: state.myId,
          since: state.mySince,
          remaining: state.remaining,
          quota: state.quota,
          onChangeHandle: () => onChangeHandle(context, handle),
          onOpenSettings: () => onOpenSettings(context),
        ),
      ),
    );
  }
}
