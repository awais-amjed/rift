import 'package:material_ui/material_ui.dart';

import '../../../../data/constants.dart';
import '../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../logic/services/search/search_query.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';

/// One place a search can look, as the panel offers it.
typedef SearchScopeChoice = ({String label, SearchScope scope});

/// Where the search looks: the conversation it was opened in first, then
/// wider. One tap moves it.
class SearchScopeChips extends StatelessWidget {
  final List<SearchScopeChoice> choices;
  final SearchScope selected;
  final ValueChanged<SearchScope> onSelect;

  const SearchScopeChips({
    super.key,
    required this.choices,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final choice in choices)
          _chip(theme, choice, on: choice.scope == selected),
      ],
    );
  }

  Widget _chip(ThemeState theme, SearchScopeChoice choice, {required bool on}) {
    final radius = BorderRadius.circular(K.radiusPill);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: radius,
        onTap: on ? null : () => onSelect(choice.scope),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: on ? theme.channelActiveBg : null,
            borderRadius: radius,
            border: Border.all(
              color: on ? theme.channelActiveBorder : theme.borderPrimary,
            ),
          ),
          child: Text(
            choice.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.chip.copyWith(
              color: on ? theme.textPrimary : theme.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}
