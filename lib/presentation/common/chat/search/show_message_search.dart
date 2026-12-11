import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../../data/constants.dart';
import '../../../../logic/cubits/message_search/message_search_cubit.dart';
import '../../../responsive/shell_scope.dart';
import '../../anchored_panel.dart';
import '../../show_custom_dialog.dart';
import 'message_search_panel.dart';
import 'search_scope_chips.dart';

/// Open the search panel from the header's magnifier, [anchor]: hanging from
/// it on a desktop, a page on a phone. See [MessageSearchPanel].
///
/// [choices] starts with the conversation it is opened in. The same one
/// opened again finds what was searched last; another starts over. [words]
/// go in the field, as typed in the quick switcher.
///
/// [centred] opens it on a desktop where the quick switcher sits, for a
/// search begun there: nothing is left on screen for it to hang from.
Future<void> showMessageSearch(
  BuildContext anchor, {
  required List<SearchScopeChoice> choices,
  required String? Function(SearchHit hit) whereOf,
  required void Function(SearchHit hit) onOpen,
  bool needsUpdate = false,
  String? words,
  bool centred = false,
}) {
  final cubit = anchor.read<MessageSearchCubit>()..openIn(choices.first.scope);
  if (words != null) cubit.setQuery(words);
  final compact = anchor.layoutMode.isCompact;
  final panel = BlocProvider.value(
    value: cubit,
    child: MessageSearchPanel(
      choices: choices,
      whereOf: whereOf,
      onOpen: onOpen,
      needsUpdate: needsUpdate,
      asPage: compact,
    ),
  );
  if (compact) return showAppModal<void>(context: anchor, modal: panel);
  if (centred) {
    return showCustomDialog<void>(
      context: anchor,
      build: (_) => Align(
        alignment: const Alignment(0, -0.55),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: K.panelGutter),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: MessageSearchPanel.width,
            ),
            child: Material(type: MaterialType.transparency, child: panel),
          ),
        ),
      ),
    );
  }
  return showAnchoredPanel<void>(
    anchor: anchor,
    width: MessageSearchPanel.width,
    child: panel,
  );
}
