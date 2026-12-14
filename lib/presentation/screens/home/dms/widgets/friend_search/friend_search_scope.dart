import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../data/repositories/central_dm_repository.dart';
import '../../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../../logic/cubits/friend_search/friend_search_cubit.dart';

/// A friend search of its own for one field, kept true to the friends list.
///
/// Each search field gets its own [FriendSearchCubit], made and closed here,
/// since the sidebar's and the friends page's hold different words. The
/// friends themselves belong to `CentralDmCubit`; when its counts move,
/// somebody became a friend or stopped being one, and the question on screen
/// is asked again so the results never show somebody who left, or miss
/// somebody who just accepted.
class FriendSearchScope extends StatelessWidget {
  /// What the cubit asks instead of central, in a widget test.
  @visibleForTesting
  static CentralDmRepository? repositoryOverride;

  final Widget child;

  const FriendSearchScope({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => FriendSearchCubit(repo: repositoryOverride),
      child: BlocListener<CentralDmCubit, CentralDmState>(
        listenWhen: (prev, curr) => prev.friends.counts != curr.friends.counts,
        listener: (context, _) => context.read<FriendSearchCubit>().refresh(),
        child: child,
      ),
    );
  }
}
