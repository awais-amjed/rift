import 'package:material_ui/material_ui.dart';

import '../../logic/cubits/theme/theme_cubit.dart';

/// How a mention that reaches somebody is drawn: in a message, and in the
/// composer as it is typed, so the two look alike.
TextStyle mentionStyle(TextStyle base, ThemeState theme) => base.copyWith(
  color: theme.accentBright,
  fontWeight: FontWeight.w600,
  backgroundColor: theme.accentBright.withValues(alpha: 0.12),
);
