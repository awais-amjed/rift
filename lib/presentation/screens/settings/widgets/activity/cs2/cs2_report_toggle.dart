import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../../logic/helper_methods.dart';
import '../../../../../../logic/services/cs2/cs2_config.dart';
import '../../setting_toggle_row.dart';

/// Writes CS2's Game State Integration file, or takes it away (#27).
class Cs2ReportToggle extends StatefulWidget {
  const Cs2ReportToggle({super.key});

  @override
  State<Cs2ReportToggle> createState() => _Cs2ReportToggleState();
}

class _Cs2ReportToggleState extends State<Cs2ReportToggle> {
  bool _busy = false;

  Future<void> _set(bool on) async {
    final app = context.read<AppCubit>();
    setState(() => _busy = true);
    // The settings are read again after each wait, so a choice made in the
    // meantime (one person's, from a menu) is not written back over.
    if (on) {
      final token = app.state.deadPlayers.token ?? Cs2Config.newToken();
      final result = await Cs2Config.install(token);
      if (result.ok) {
        app.setDeadPlayers(
          app.state.deadPlayers.copyWith(report: true, token: token),
        );
      } else {
        HelperMethods.showError(error: result.error);
      }
    } else {
      await Cs2Config.remove();
      app.setDeadPlayers(app.state.deadPlayers.copyWith(report: false));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final report = context.select<AppCubit, bool>(
      (app) => app.state.deadPlayers.report,
    );
    return SettingToggleRow(
      title: 'Know when players die',
      description:
          'Mute or lower dead players in your call. The call sees when you '
          'die too. Restart CS2 once after turning this on.',
      value: report,
      onChanged: _busy ? null : _set,
    );
  }
}
