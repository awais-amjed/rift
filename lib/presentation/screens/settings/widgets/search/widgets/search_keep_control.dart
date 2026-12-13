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
import 'search_keep_layout.dart';
import 'search_keep_save_bar.dart';

/// How many of each conversation's messages search keeps: Newest with a
/// number, or Everything (`docs/message-search/SETTINGS_TAB.md`).
///
/// **Nothing is applied until Save.** A level change trims every
/// conversation at once, and raising it downloads them all again, so a
/// switch applied as it was pressed deleted and fetched the history again
/// on every flip. The segments, the box and the picks change a draft, which
/// the estimate follows; Save (or Enter in the box) applies it, Cancel
/// puts back what is kept, and leaving the tab drops it.
class SearchKeepControl extends StatefulWidget {
  /// What is kept now.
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

  /// The draft's mode; its number is the box.
  late bool _everything;

  @override
  void initState() {
    super.initState();
    _everything = widget.level.isEverything;
    _box = TextEditingController(text: _textOf(widget.level))
      ..addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(SearchKeepControl old) {
    super.didUpdateWidget(old);
    if (widget.level != old.level) _reset();
  }

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  /// Everything shows no number, and Newest from it always starts at
  /// [SearchKeepControl.fromEverything].
  static String _textOf(SearchLevel level) =>
      '${level.keep ?? SearchKeepControl.fromEverything}';

  /// What would be saved, or null while the box holds no number.
  SearchLevel? get _draft {
    if (_everything) return const SearchLevel.everything();
    final count = int.tryParse(_box.text);
    return count == null ? null : SearchLevel.newest(count);
  }

  /// The draft differs, or the box shows a number other than the kept one
  /// that clamps to it (10 over 50 kept), which Save puts right.
  bool get _changed =>
      _draft != widget.level ||
      (!_everything && _box.text != _textOf(widget.level));

  /// Whether the draft keeps fewer than now, which deletes older messages.
  bool get _lowering {
    final draft = _draft;
    if (draft == null || draft.isEverything) return false;
    final kept = widget.level.keep;
    return kept == null || draft.keep! < kept;
  }

  void _reset() {
    _everything = widget.level.isEverything;
    _box.text = _textOf(widget.level);
  }

  void _save() {
    final level = _draft;
    if (level == null) return;
    // Held to 50..100,000: the box shows what was kept.
    if (!level.isEverything) _box.text = '${level.keep}';
    if (level != widget.level) widget.onChanged(level);
  }

  void _cancel() => setState(_reset);

  void _pickAll(bool all) => setState(() => _everything = all);

  void _pickPreset(int i) => _box.text = '${SearchKeepControl.presets[i]}';

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final quiet = AppText.body.copyWith(color: theme.textSecondary);
    final draft = _draft;
    // One tap region: on a computer a click on a pick, a segment or Save
    // would otherwise take the focus from the box, and Enter after it
    // saved nothing.
    return TextFieldTapRegion(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          SearchKeepLayout(
            mode: SegmentedControl<bool>(
              options: const [
                SegmentOption(value: false, label: 'Newest'),
                SegmentOption(value: true, label: 'Everything'),
              ],
              value: _everything,
              onChanged: _pickAll,
            ),
            number: _everything
                ? null
                : Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Keep the newest', style: quiet),
                      SizedBox(
                        width: 112,
                        child: AppTextField(
                          controller: _box,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      Text('messages', style: quiet),
                    ],
                  ),
            picks: _everything
                ? null
                : ChipSelector(
                    options: [
                      for (final n in SearchKeepControl.presets)
                        NumberFormat.decimalPattern().format(n),
                    ],
                    selectedIndex: SearchKeepControl.presets.indexOf(
                      draft?.keep ?? -1,
                    ),
                    onSelected: _pickPreset,
                  ),
            estimate: SearchKeepEstimate(
              level: draft ?? SearchLevel.fifty,
              stats: widget.stats,
            ),
          ),
          if (_changed)
            SearchKeepSaveBar(
              lowering: _lowering,
              onSave: draft == null ? null : _save,
              onCancel: _cancel,
            ),
        ],
      ),
    );
  }
}
