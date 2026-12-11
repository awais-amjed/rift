import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../common/search_field/search_pill.dart';

/// The search row at the top of Manage server › Members.
///
/// It exists because the list below it is a page rather than the whole roster
/// (`member_directory`). Scrolling to somebody is fine at fifty members and useless
/// at five thousand, so the way to reach a person is to name them — and the
/// answer comes from the database, which is the only thing that has seen all of
/// them.
///
/// Debounced rather than searching per keystroke: the field is for typing a
/// name into, and a request per letter would spend five round trips answering
/// about prefixes nobody meant.
class MembersSearchField extends StatefulWidget {
  /// Fires with the settled query — empty when the field is cleared, which the
  /// dialog reads as "go back to the paged list".
  final ValueChanged<String> onChanged;

  const MembersSearchField({super.key, required this.onChanged});

  @override
  State<MembersSearchField> createState() => _MembersSearchFieldState();
}

class _MembersSearchFieldState extends State<MembersSearchField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _timer?.cancel();
    // Clearing takes effect at once. Waiting a quarter second to go back to a
    // list that is already loaded is a pause with nothing behind it.
    if (value.trim().isEmpty) {
      widget.onChanged('');
    } else {
      _timer = Timer(K.searchDebounce, () => widget.onChanged(value));
    }
  }

  @override
  Widget build(BuildContext context) {
    // No side inset of its own: the page it sits on already gives it one,
    // and a second 20px left the box narrower than the list it filters.
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SearchPill(
        controller: _controller,
        focusNode: _focusNode,
        hint: 'Search members…',
        onChanged: _onChanged,
        onInset: true,
      ),
    );
  }
}
