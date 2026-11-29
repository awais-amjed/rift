import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/constants.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/helper_methods.dart';
import 'package:rift/presentation/common/app_toast.dart';
import 'package:rift/presentation/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'support/memory_storage.dart';

/// A toast goes by itself, and stacked ones stand apart.
///
/// toastification shows a toast only after the next frame but starts its
/// timer at once, so one asked for while Rift drew nothing (in the
/// background on Windows) ran out unseen, then went up and never left.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  // As main.dart has it: inside the app, which brings the theme.
  Future<void> app(WidgetTester tester) => tester.pumpWidget(
    BlocProvider<ThemeCubit>(
      create: (_) => ThemeCubit(),
      child: Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.dark(context.read<ThemeCubit>().state.palette),
          builder: (context, child) => ToastificationWrapper(
            config: const ToastificationConfig(
              alignment: Alignment.topRight,
              itemWidth: AppToast.maxWidth,
            ),
            child: child!,
          ),
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    ),
  );

  // The overlay lays toasts out offstage as far as finders are concerned.
  final toasts = find.byType(AppToast, skipOffstage: false);

  void showTwo() {
    HelperMethods.showToast(title: 'Clipping', description: 'Ari is clipping');
    HelperMethods.showToast(title: 'Clipped', description: 'Gus clipped it');
  }

  Future<void> frames(WidgetTester tester, Duration length) async {
    final end = length.inMilliseconds ~/ 100;
    for (var i = 0; i < end; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // One test, one tree: toastification is a global that keeps its first
  // tree's overlay, so a second test's toasts went nowhere and passed.
  testWidgets('toasts go after their time, never late, with a gap between', (
    tester,
  ) async {
    await app(tester);
    showTwo();
    await frames(tester, const Duration(seconds: 1));
    expect(toasts, findsNWidgets(2));
    // The card inside each AppToast, without the gap below it.
    final cards = [
      for (var i = 0; i < 2; i++)
        tester.getRect(
          find
              .descendant(
                of: toasts.at(i),
                matching: find.byType(Container),
                skipOffstage: false,
              )
              .first,
        ),
    ]..sort((a, b) => a.top.compareTo(b.top));
    expect(cards[1].top - cards[0].bottom, greaterThanOrEqualTo(K.toastGap));
    await frames(tester, const Duration(seconds: 3));
    expect(toasts, findsNothing);

    // Rift draws nothing for 4 s after they are asked for: their 3 s run
    // out before they are listed. They are dropped, not left up for good.
    showTwo();
    await tester.pump(const Duration(seconds: 4));
    await frames(tester, const Duration(seconds: 10));
    expect(toasts, findsNothing);

    // And the next one still shows.
    HelperMethods.showToast(title: 'Later', description: 'on time');
    await frames(tester, const Duration(seconds: 1));
    expect(toasts, findsOneWidget);
    await frames(tester, const Duration(seconds: 3));
    expect(toasts, findsNothing);
  });
}
