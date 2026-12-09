import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/screenshare/screenshare_cubit.dart';
import 'package:rift/logic/share_about/show_what_i_share_listener.dart';

import 'support/memory_storage.dart';

class _Share extends Cubit<ScreenshareState> implements ScreenshareCubit {
  _Share() : super(const ScreenshareState());

  final told = <bool>[];

  @override
  Future<void> setShowWhatIShare(bool show) async => told.add(show);

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Show what I share" lives in Settings now, so a share already running
/// hears it flip there rather than only the next share.
void main() {
  setUp(() => HydratedBloc.storage = MemoryStorage());

  testWidgets('a flip reaches the running share, once', (tester) async {
    final app = AppCubit();
    final share = _Share();
    addTearDown(app.close);
    addTearDown(share.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AppCubit>.value(value: app),
          BlocProvider<ScreenshareCubit>.value(value: share),
        ],
        child: const ShowWhatIShareListener(child: SizedBox()),
      ),
    );
    final settings = app.state.screenShareSettings;
    app.setScreenShareSettings(settings.copyWith(showWhatIShare: false));
    await tester.pump();
    app.setScreenShareSettings(
      settings.copyWith(showWhatIShare: false, shareAudio: false),
    );
    await tester.pump();
    expect(share.told, [false]);
  });
}
