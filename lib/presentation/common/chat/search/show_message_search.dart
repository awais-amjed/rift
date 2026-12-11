import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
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
/// opened again finds what was searched last; another starts over.
Future<void> showMessageSearch(
  BuildContext anchor, {
  required List<SearchScopeChoice> choices,
  required String? Function(SearchHit hit) whereOf,
  required void Function(SearchHit hit) onOpen,
  bool needsUpdate = false,
}) {
  final cubit = anchor.read<MessageSearchCubit>()..openIn(choices.first.scope);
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
  return showAnchoredPanel<void>(
    anchor: anchor,
    width: MessageSearchPanel.width,
    child: panel,
  );
}
