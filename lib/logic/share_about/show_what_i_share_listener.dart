import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubits/app/app_cubit.dart';
import '../cubits/screenshare/screenshare_cubit.dart';

/// Hands "Show what I share" (#24), set in Settings → Activity, to a share
/// that is already running, so turning it off there hides what the share
/// shows at once rather than from the next share.
class ShowWhatIShareListener extends StatelessWidget {
  final Widget child;

  const ShowWhatIShareListener({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return BlocListener<AppCubit, AppState>(
      listenWhen: (prev, curr) =>
          prev.screenShareSettings.showWhatIShare !=
          curr.screenShareSettings.showWhatIShare,
      listener: (context, app) => context
          .read<ScreenshareCubit>()
          .setShowWhatIShare(app.screenShareSettings.showWhatIShare),
      child: child,
    );
  }
}
