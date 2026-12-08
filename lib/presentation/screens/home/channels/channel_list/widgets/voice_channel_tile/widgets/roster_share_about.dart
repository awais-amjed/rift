import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../../data/classes/share_about.dart';
import '../../../../../../../../logic/cubits/share_about/share_about_cubit.dart';
import '../../../../../../../common/share_about_label.dart';
import '../../../../../../../theme/app_text.dart';
import '../../../../../../../theme/theme_context.dart';
import 'roster_row_metrics.dart';

/// What somebody in a voice channel is sharing (#24), at the end of their
/// row in place of the plain screen mark: "Playing Counter-Strike 2" with
/// the game's icon. In the row rather than under it, since every row in the
/// card is one height (`RosterRowMetrics`).
///
/// [of] answers what to draw for whom, so a row knows whether to leave its
/// own screen mark out.
class RosterShareAbout extends StatelessWidget {
  final ShareAbout about;

  const RosterShareAbout({super.key, required this.about});

  /// The widest it gets, so the name keeps most of the row.
  static const double _maxWidth = 120;

  /// [userId]'s share description, when they are [sharing] and this device
  /// could open it.
  static ShareAbout? of(
    BuildContext context, {
    required String userId,
    required bool sharing,
  }) => context.select<ShareAboutCubit, ShareAbout?>(
    (cubit) => sharing ? cubit.state.byUser[userId] : null,
  );

  @override
  Widget build(BuildContext context) {
    final metrics = RosterRowMetrics.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: ShareAboutLabel(
        about: about,
        style: AppText.meta,
        color: context.theme.accentBright,
        iconSize: metrics.iconSize + 3,
      ),
    );
  }
}
