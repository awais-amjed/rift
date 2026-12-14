import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../common/anchored_panel.dart';
import '../../../../../common/app_sheet.dart';
import '../../../../../common/popover_surface.dart';
import '../../../../../responsive/shell_scope.dart';
import '../../../../../routing/app_routes.dart';
import '../../../../settings/widgets/settings_tab.dart';
import '../change_handle_dialog.dart';
import 'central_account_card.dart';

/// Your Rift account, opened from [anchor]: a panel rising from the account
/// bar at the foot of the column on a desktop, a sheet on a phone.
///
/// What the card offers that leads elsewhere — changing the handle, the
/// settings — closes it first and goes on from [anchor], which outlives it.
Future<void> showCentralAccount(BuildContext anchor, {bool above = true}) {
  void leaveThen(BuildContext card, void Function() next) {
    Navigator.of(card).pop();
    if (anchor.mounted) next();
  }

  Widget card({required bool sheet}) => _LiveCard(
    sheet: sheet,
    onChangeHandle: (card, handle) =>
        leaveThen(card, () => showChangeHandle(anchor, handle)),
    onOpenSettings: (card) => leaveThen(
      card,
      () => anchor.push(
        AppRoutes.settings,
        extra: const SettingsTarget(SettingsTab.backup),
      ),
    ),
  );

  if (anchor.layoutMode.isCompact) {
    return showAppSheet<void>(anchor, card(sheet: true));
  }
  return showAnchoredPanel<void>(
    anchor: anchor,
    width: CentralAccountCard.width,
    above: above,
    alignLeft: true,
    child: card(sheet: false),
  );
}

/// The card, kept up to date while it is open: the messages left go down as
/// you send, and a changed handle shows at once.
class _LiveCard extends StatelessWidget {
  final bool sheet;
  final void Function(BuildContext card, String handle) onChangeHandle;
  final void Function(BuildContext card) onOpenSettings;

  const _LiveCard({
    required this.sheet,
    required this.onChangeHandle,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<CentralDmCubit>().state;
    final handle = state.myHandle;
    if (handle == null) return const SizedBox.shrink();
    final card = CentralAccountCard(
      handle: handle,
      accountId: state.myId,
      since: state.mySince,
      remaining: state.remaining,
      quota: state.quota,
      onChangeHandle: () => onChangeHandle(context, handle),
      onOpenSettings: () => onOpenSettings(context),
    );
    if (sheet) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: card,
        ),
      );
    }
    return PopoverSurface(padding: const EdgeInsets.all(14), child: card);
  }
}
