import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../data/constants.dart';
import '../../../../../../theme/app_text.dart';
import '../../../../../../theme/theme_context.dart';

/// The line under your account: how long it has been there, who can add you,
/// and the day's messages left. A fact central has not answered yet is left
/// out rather than guessed.
class AccountFacts extends StatelessWidget {
  final DateTime? since;
  final int? remaining;
  final int? quota;

  const AccountFacts({super.key, this.since, this.remaining, this.quota});

  /// How long the account has been there, in the words both the desktop's
  /// box and the phone's sheet use.
  static String sinceLine(DateTime since) =>
      'Rift account since ${DateFormat('MMM y').format(since)}';

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final style = AppText.secondary.copyWith(color: theme.textTertiary);
    Widget fact(IconData icon, String text, {Color? tint}) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(icon, size: K.iconTiny, color: tint ?? theme.textQuaternary),
        Flexible(child: Text(text, style: style)),
      ],
    );
    final since = this.since;
    final remaining = this.remaining;
    final quota = this.quota;
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        if (since != null)
          fact(Icons.public, sinceLine(since), tint: theme.accentBright),
        fact(
          Icons.lock_outline_rounded,
          'Only people who type your handle exactly can add you',
        ),
        if (remaining != null && quota != null)
          fact(
            Icons.chat_bubble_outline_rounded,
            '$remaining of $quota messages left today',
          ),
      ],
    );
  }
}
