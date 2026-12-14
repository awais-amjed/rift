import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/friend_search/friend_search_cubit.dart';
import '../../../../../common/search_field/search_pill.dart';

/// "Search your N friends", over the All tab. It searches central rather
/// than the rows on screen, since a tab pages and the friend you want may
/// not be loaded yet.
class FriendsSearchField extends StatefulWidget {
  final int count;

  const FriendsSearchField({super.key, required this.count});

  @override
  State<FriendsSearchField> createState() => _FriendsSearchFieldState();
}

class _FriendsSearchFieldState extends State<FriendsSearchField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final search = context.read<FriendSearchCubit>();
    final count = widget.count;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SearchPill(
        controller: _controller,
        focusNode: _focus,
        hint: count == 1 ? 'Search your friend' : 'Search your $count friends',
        onChanged: search.search,
        onClear: () {
          _controller.clear();
          search.search('');
        },
      ),
    );
  }
}
