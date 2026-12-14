import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// Home's second line on a phone: what Rift DMs are, as the desktop
/// column's header says it, or that there is no account signed in. Your
/// handle is on the account button at the end of the bar
/// (`HomeAccountButton`).
class SwitcherHomeLine extends StatelessWidget {
  const SwitcherHomeLine({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final signedIn = context.select<CentralDmCubit, bool>(
      (c) => c.state.status != CentralDmStatus.signedOut,
    );
    final style = AppText.label.copyWith(
      fontWeight: FontWeight.w400,
      color: theme.textTertiary,
    );
    if (signedIn) {
      return Text(
        'Private chats, across every server',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return Row(
      spacing: 5,
      children: [
        Icon(
          Icons.cloud_off_outlined,
          size: K.iconTiny,
          color: theme.textQuaternary,
        ),
        Text('Not signed in', style: style),
      ],
    );
  }
}
