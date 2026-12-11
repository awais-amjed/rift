import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/classes/search_level.dart';
import '../../../../../../data/constants.dart';
import '../../../../../../logic/services/search/search_index.dart';
import '../../../../../common/app_text_field.dart';
import '../../../../../common/chip_selector.dart';
import '../../../../../common/segmented_control.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import '../search_estimate.dart';

/// How many of each conversation's messages search keeps: Newest with a
/// number, or Everything (`docs/message-search/SETTINGS_TAB.md`).
///
/// **The number applies on Enter or when the box loses focus, never per
/// key.** A level change trims every conversation at once, so typing "5000"
/// a key at a time would pass through 5, trimmed to 50, and throw away what
/// the download had fetched. The estimate follows the box as it is typed.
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

  /// What Newest starts at when it is picked from Everything.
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
      ..addListener(_typed);
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(SearchKeepControl old) {
    super.didUpdateWidget(old);
    if (widget.level != old.level) {
      _applied = widget.level;
      if (!_focus.hasFocus && widget.level.keep != null) {
        _box.text = _textOf(widget.level);
      }
    }
  }

  @override
  void dispose() {
    _box.dispose();
    _focus.dispose();
    super.dispose();
  }

  static String _textOf(SearchLevel level) =>
      '${level.keep ?? SearchKeepControl.fromEverything}';

  void _typed() => setState(() {});

  int? get _typedCount => int.tryParse(_box.text);

  void _commit() {
    if (widget.level.isEverything) return;
    final count = _typedCount;
    if (count == null) {
      _box.text = _textOf(_applied);
      return;
    }
    final level = SearchLevel.newest(count);
    // Held to 50..100,000: the box shows what was kept.
    if ('${level.keep}' != _box.text) _box.text = '${level.keep}';
    _apply(level);
  }

  void _apply(SearchLevel level) {
    if (level == _applied) return;
    _applied = level;
    widget.onChanged(level);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final everything = widget.level.isEverything;
    final quiet = AppText.body.copyWith(color: theme.textSecondary);
    return Column(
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
            onChanged: (all) => _apply(
              all
                  ? const SearchLevel.everything()
                  : SearchLevel.newest(
                      _typedCount ?? SearchKeepControl.fromEverything,
                    ),
            ),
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
            onSelected: (i) {
              final level = SearchLevel.newest(SearchKeepControl.presets[i]);
              _box.text = '${level.keep}';
              _apply(level);
            },
          ),
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.storage_rounded,
                size: K.iconInline,
                color: theme.textTertiary,
              ),
            ),
            Expanded(
              child: Text(
                _estimate(everything),
                style: AppText.secondary.copyWith(color: theme.textTertiary),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _estimate(bool everything) {
    if (everything) {
      return 'Depends on how long each history is. It downloads in the '
          'background, the oldest last.';
    }
    final level = SearchLevel.newest(_typedCount ?? SearchLevel.min);
    final about = SearchEstimate.label(level, widget.stats);
    final conversations = widget.stats.conversations;
    if (about == null) return 'An estimate shows once search holds anything.';
    return '$about for $conversations '
        '${conversations == 1 ? 'conversation' : 'conversations'}, less '
        'where one is shorter.';
  }
}
