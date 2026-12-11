import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../logic/services/host_platform.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// The "Jump to…" line under the server header — the entry point to the quick
/// switcher.
///
/// It reads as a search field but is a button: the field itself lives in the
/// switcher, so there is only one place that owns the query. A quiet line, an
/// icon and grey words with no box until the pointer is on it: as a filled
/// field it looked the same as the Inbox button under it, and the Inbox is
/// the one people missed (owner, Dec 3). Ctrl K reaches it from anywhere, so
/// the line is mostly a reminder that the switcher is there.
class JumpField extends StatelessWidget {
  final VoidCallback onTap;

  const JumpField({super.key, required this.onTap});

  /// The modifier is named for the platform the user is actually on —
  /// showing ⌘ on Linux would just be wrong.
  static String get shortcutLabel =>
      defaultTargetPlatform == TargetPlatform.macOS ? '⌘K' : 'Ctrl K';

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final radius = BorderRadius.circular(K.radiusRow);
    return Padding(
      // The Inbox under it takes no top gap of its own: this sets it. The
      // field's old height and spacing, kept when its box went (owner).
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: radius,
          hoverColor: themeState.bgHover,
          onTap: onTap,
          child: Container(
            height: K.fieldHeight,
            // A channel row's inset, so the magnifier lines up with the
            // channels' glyphs below.
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              spacing: 8,
              children: [
                Icon(
                  Icons.search_rounded,
                  size: K.iconInline,
                  color: themeState.textQuaternary,
                ),
                Expanded(
                  child: Text(
                    // What the switcher it opens finds: channels, and the
                    // messages where this device keeps them (not the web).
                    // "Jump to anything…" promised people too, and typing a
                    // name found nothing. Keep it short: the sidebar is a
                    // fixed width and the Ctrl K hint takes a bite out of it.
                    kIsWeb
                        ? (HostPlatform.isMobile
                              ? 'Jump to…'
                              : 'Jump to a channel…')
                        : 'Jump or search…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.secondary.copyWith(
                      color: themeState.textQuaternary,
                    ),
                  ),
                ),
                // A phone has no Ctrl key to press, so the hint is
                // instructions for a keyboard that isn't there — and the
                // width it takes is width the line wanted.
                if (!HostPlatform.isMobile) _buildKbdChip(themeState),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKbdChip(ThemeState themeState) {
    return Text(
      shortcutLabel,
      style: AppText.kbd.copyWith(color: themeState.textQuaternary),
    );
  }
}
