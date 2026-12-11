import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/search_level.dart';
import '../../../../../../logic/services/search/search_index.dart';
import '../../../../../common/app_text_field.dart';
import '../../../../../common/chip_selector.dart';
import '../../../../../common/segmented_control.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'search_keep_estimate.dart';

/// Over the widget budget and one job: the number box and the rules for
/// when what it holds is applied, which only work kept together.
///
/// How many of each conversation's messages search keeps: Newest with a
/// number, or Everything (`docs/message-search/SETTINGS_TAB.md`).
///
/// **A level change trims every conversation at once, so only a number the
/// person meant is ever applied.** The box applies on Enter, when the focus
/// leaves it for something else, or when the tab closes with it focused.
/// Never per key: "5000" typed a key at a time would pass through 5, trimmed
/// to 50. Never when the window loses focus, which takes the focus away
/// with the number half typed. And the control's own segments and picks
/// keep the focus (one tap region), so pressing one mid-edit applies only
/// what was pressed. The estimate follows the box as it is typed.
class SearchKeepControl extends StatefulWidget {
  final SearchLevel level;
  final SearchStats stats;
  final ValueChanged<SearchLevel> onChanged;

  const SearchKeepControl({
    super.key,
    required this.level,
    required this.stats,
    required this.onChanged,
  });

  /// One tap each: the default, and the steps people are likely to want.
  static const presets = [50, 500, 1000, 5000];

  /// Where Newest starts when it is picked from Everything.
  static const fromEverything = 1000;

  @override
  State<SearchKeepControl> createState() => _SearchKeepControlState();
}

class _SearchKeepControlState extends State<SearchKeepControl> {
  late final TextEditingController _box;
  final FocusNode _focus = FocusNode();

  /// The last level this control asked for. Enter both submits and takes
  /// the focus away, so one number would otherwise be applied twice before
  /// the parent rebuilds with it.
  late SearchLevel _applied;

  @override
  void initState() {
    super.initState();
    _applied = widget.level;
    _box = TextEditingController(text: _textOf(widget.level))
      ..addListener(() => setState(() {}));
    _focus.addListener(() {
      if (_focus.hasFocus) return;
      // The window going to the background takes the focus too; it comes
      // back to the box with the text as it was.
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      _commit();
    });
  }

  @override
  void didUpdateWidget(SearchKeepControl old) {
    super.didUpdateWidget(old);
    if (widget.level != old.level) {
      _applied = widget.level;
      if (!_focus.hasFocus) _box.text = _textOf(widget.level);
    }
  }

  @override
  void dispose() {
    // A focused field going away tells nobody (the field is torn down
    // first), so a number typed and then left by the back arrow is applied
    // here, once the tree is unlocked. One already applied is [_applied].
    final level = _typedLevel;
    if (level != null && level != _applied) {
      final apply = widget.onChanged;
      scheduleMicrotask(() => apply(level));
    }
    _box.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Everything shows no number, and Newest from it always starts at
  /// [SearchKeepControl.fromEverything].
  static String _textOf(SearchLevel level) =>
      '${level.keep ?? SearchKeepControl.fromEverything}';

  /// What the box asks for, or null when it is empty or Everything is on.
  SearchLevel? get _typedLevel {
    if (_applied.isEverything) return null;
    final count = int.tryParse(_box.text);
    return count == null ? null : SearchLevel.newest(count);
  }

  void _commit() {
    if (_applied.isEverything) return;
    final level = _typedLevel;
    if (level == null) {
      _box.text = _textOf(_applied);
      return;
    }
    // Held to 50..100,000: the box shows what was kept.
    if ('${level.keep}' != _box.text) _box.text = '${level.keep}';
    _apply(level);
  }

  void _apply(SearchLevel level) {
    if (level == _applied) return;
    _applied = level;
    if (level.isEverything) _box.text = _textOf(level);
    widget.onChanged(level);
  }

  void _pickAll(bool all) {
    if (all == _applied.isEverything) return;
    _apply(
      all
          ? const SearchLevel.everything()
          : SearchLevel.newest(
              int.tryParse(_box.text) ?? SearchKeepControl.fromEverything,
            ),
    );
  }

  void _pickPreset(int i) {
    final level = SearchLevel.newest(SearchKeepControl.presets[i]);
    _box.text = '${level.keep}';
    _apply(level);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final everything = widget.level.isEverything;
    final quiet = AppText.body.copyWith(color: theme.textSecondary);
    final shown =
        _typedLevel ?? (everything ? widget.level : SearchLevel.fifty);
    return TextFieldTapRegion(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: SegmentedControl<bool>(
              options: const [
                SegmentOption(value: false, label: 'Newest'),
                SegmentOption(value: true, label: 'Everything'),
              ],
              value: everything,
              onChanged: _pickAll,
            ),
          ),
          if (!everything) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Keep the newest', style: quiet),
                SizedBox(
                  width: 112,
                  child: AppTextField(
                    controller: _box,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onSubmitted: (_) => _commit(),
                  ),
                ),
                Text('messages', style: quiet),
              ],
            ),
            const SizedBox(height: 10),
            ChipSelector(
              options: [
                for (final n in SearchKeepControl.presets)
                  NumberFormat.decimalPattern().format(n),
              ],
              selectedIndex: SearchKeepControl.presets.indexOf(
                widget.level.keep ?? -1,
              ),
              onSelected: _pickPreset,
            ),
          ],
          const SizedBox(height: 12),
          SearchKeepEstimate(level: shown, stats: widget.stats),
        ],
      ),
    );
  }
}
