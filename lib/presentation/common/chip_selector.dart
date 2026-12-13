import 'package:material_ui/material_ui.dart';

import '../../data/constants.dart';
import '../theme/app_text.dart';
import 'selectable_surface.dart';

/// A row of tappable pills where exactly one is selected at a time — invite
/// expiry, max uses.
///
/// The pills size to their own labels and wrap, rather than dividing the row
/// evenly: "1 hour" and "Never" are short words, and stretching them to equal
/// thirds turns a compact set of options into a row of wide empty buttons.
class ChipSelector extends StatelessWidget {
  final List<String> options;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// One row split evenly, for a few short numbers across a phone's width
  /// (Settings › Search's quick picks), where pills by their labels left
  /// a ragged gap at the end and were small to tap.
  final bool even;

  const ChipSelector({
    super.key,
    required this.options,
    required this.selectedIndex,
    required this.onSelected,
    this.even = false,
  });

  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final chips = List.generate(options.length, (i) {
      final selected = i == selectedIndex;
      final style = selected
          ? AppText.secondaryStrong
          : AppText.secondary.copyWith(fontWeight: FontWeight.w500);
      return SelectableSurface(
        selected: selected,
        onTap: () => onSelected(i),
        borderRadius: BorderRadius.circular(K.radiusPill),
        padding: even
            ? const EdgeInsets.symmetric(vertical: 8)
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: even
            // A number never splits across lines; with large text it
            // shrinks to fit its quarter instead.
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(options[i], maxLines: 1, style: style),
              )
            : Text(options[i], style: style),
      );
    });
    if (even) {
      // One height for all: a label shrunk to fit would leave its pill
      // shorter than its neighbours.
      return IntrinsicHeight(
        child: Row(
          spacing: _gap,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final chip in chips) Expanded(child: chip)],
        ),
      );
    }
    return Wrap(spacing: _gap, runSpacing: _gap, children: chips);
  }
}
