import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/constants.dart';
import '../../../../../../logic/services/search/search_overview.dart';
import '../../../../../common/server_icon.dart';
import '../../../../../common/status_chip.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/custom_colors.dart';
import '../../../../../theme/theme_context.dart';

/// One server in [SearchServerList]: its icon and name, what search keeps
/// from it or why it keeps nothing, and its state.
class SearchServerTile extends StatelessWidget {
  final SearchServerRow row;

  const SearchServerTile({super.key, required this.row});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final server = row.server;
    final chip = _chip(theme.textTertiary);
    final name = Text(
      server?.name ?? 'Direct messages',
      style: AppText.row.copyWith(color: theme.textPrimary),
    );
    final detail = Text(
      _detail,
      style: AppText.secondary.copyWith(height: 1.4, color: theme.textTertiary),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      // On a phone the state goes under the name: beside it, it left the
      // reason a few words wide and the row many lines tall.
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < _sideBySide;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (server != null)
                ServerIcon(
                  supabaseUrl: server.supabaseUrl,
                  serverId: server.id,
                  name: server.name,
                  iconPath: server.iconPath,
                  size: K.serverIconResult,
                )
              else
                SizedBox.square(
                  dimension: K.serverIconResult,
                  child: Icon(
                    Icons.forum_outlined,
                    size: K.iconRow,
                    color: theme.textSecondary,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [name, if (narrow) chip, detail],
                ),
              ),
              if (!narrow) chip,
            ],
          );
        },
      ),
    );
  }

  /// Below this the state moves under the name.
  static const double _sideBySide = 440;

  String get _detail => switch (row.state) {
    SearchServerState.needsUpdate =>
      row.server == null
          ? "Rift's account service can't be searched yet."
          : 'Its owner needs to update the server. Until then search '
                "can't find anything there.",
    SearchServerState.notChecked =>
      'Rift asks whether it can be searched the next time it reaches it.',
    SearchServerState.searchable => switch (row.messages) {
      0 => 'Nothing kept yet.',
      1 => '1 message',
      final n => '${NumberFormat.decimalPattern().format(n)} messages',
    },
  };

  /// [unknown] for a server not asked yet: no status colour, as nothing is
  /// wrong with it.
  Widget _chip(Color unknown) => switch (row.state) {
    SearchServerState.needsUpdate => const StatusChip(
      icon: Icons.warning_amber_rounded,
      label: 'Needs an update',
      color: CustomColors.warning,
    ),
    SearchServerState.notChecked => StatusChip(
      icon: Icons.schedule_rounded,
      label: 'Not checked yet',
      color: unknown,
    ),
    SearchServerState.searchable => const StatusChip(
      icon: Icons.check_rounded,
      label: 'Searchable',
      color: CustomColors.success,
    ),
  };
}
