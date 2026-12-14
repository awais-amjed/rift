import 'package:material_ui/material_ui.dart';

import '../../chat/widgets/header_back_button.dart';
import '../../dms/central_friends_view.dart';

/// Friends, as a page of its own: the page a desktop shows when nothing is
/// open on Home, with the way back on its title line.
class MobileFriendsPage extends StatelessWidget {
  const MobileFriendsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const CentralFriendsView(leading: HeaderBackButton());
  }
}
