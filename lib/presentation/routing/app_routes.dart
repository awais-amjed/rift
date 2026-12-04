import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/enums/auth_status.dart';
import '../../logic/cubits/vault/vault_cubit.dart';
import '../../logic/services/open_popover.dart';
import '../../logic/services/window_dim.dart';
import '../screens/home/home_screen.dart';
import '../screens/onboarding/onboarding_screen.dart';
import '../screens/recovery_key/recovery_key_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/vault_unreadable/vault_unreadable_screen.dart';

/// The app's routes, and the redirect that sends a new user to onboarding and
/// an unacknowledged recovery key to its own screen. It re-runs whenever the
/// vault changes.
class AppRoutes {
  static GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static BuildContext get context => navigatorKey.currentContext!;

  static const String home = '/';
  static const String onboarding = '/onboarding';
  static const String recoveryKey = '/recovery-key';
  static const String settings = '/settings';
  static const String vaultUnreadable = '/vault-unreadable';

  static GoRouter router(VaultCubit vaultCubit) => GoRouter(
    initialLocation: home,
    navigatorKey: navigatorKey,
    observers: [WindowDimObserver(), OpenPopoverObserver()],
    refreshListenable: _VaultRefreshListenable(vaultCubit),
    // A place the app has no page for, from outside it: a link Android also
    // handed the router, or a stale address in a browser. Home, rather than
    // go_router's own "Page Not Found".
    onException: (_, _, router) => router.go(home),
    redirect: (context, state) {
      final vaultState = vaultCubit.state;
      final isOnboarding = state.matchedLocation == onboarding;
      final isRecoveryKey = state.matchedLocation == recoveryKey;
      final isUnreadable = state.matchedLocation == vaultUnreadable;

      // Still checking — don't redirect yet.
      if (vaultState.status == AuthStatus.unknown) return null;

      // Storage did not answer: not onboarding, which would make a vault over
      // the one that may well be there.
      if (vaultState.status == AuthStatus.unreadable) {
        return isUnreadable ? null : vaultUnreadable;
      }

      // Fresh user → must onboard.
      if (vaultState.status == AuthStatus.fresh) {
        return isOnboarding ? null : onboarding;
      }

      // Unlocked → but a recovery key that was generated and never
      // acknowledged outranks everywhere else. It exists only in memory and in
      // one temporary storage key until it is written down, so letting anyone
      // reach the app around it is how it gets lost. See [RecoveryKeyScreen].
      if (vaultState.status == AuthStatus.unlocked) {
        if (vaultState.pendingRecoveryKey != null) {
          return isRecoveryKey ? null : recoveryKey;
        }
        return (isOnboarding || isRecoveryKey || isUnreadable) ? home : null;
      }

      return null;
    },
    routes: [
      GoRoute(path: home, builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: onboarding,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: recoveryKey,
        builder: (context, state) => const RecoveryKeyScreen(),
      ),
      GoRoute(
        path: vaultUnreadable,
        builder: (context, state) => const VaultUnreadableScreen(),
      ),
      GoRoute(
        path: settings,
        builder: (context, state) =>
            SettingsScreen(target: state.extra as SettingsTarget?),
      ),
    ],
  );
}

/// Converts [VaultCubit] stream into a [Listenable] for [GoRouter.refreshListenable].
class _VaultRefreshListenable extends ChangeNotifier {
  _VaultRefreshListenable(VaultCubit cubit) {
    cubit.stream.listen((_) => notifyListeners());
  }
}
