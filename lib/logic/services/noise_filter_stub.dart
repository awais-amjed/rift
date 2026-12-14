import '../../data/classes/model_file.dart';
import '../../data/enums/noise_filter_work.dart';
import '../../data/enums/noise_suppression.dart';

/// The web's [NoiseFilter]: the browser does its own processing, so only the
/// built-in suppressor is offered.
abstract final class NoiseFilter {
  static List<NoiseSuppression> get choices => const [
    NoiseSuppression.off,
    NoiseSuppression.standard,
  ];

  static bool usesBuiltIn(NoiseSuppression mode) =>
      mode != NoiseSuppression.off;

  static NoiseSuppression inEffect(NoiseSuppression mode) =>
      mode == NoiseSuppression.off ? mode : NoiseSuppression.standard;

  static NoiseFilterWork get work => NoiseFilterWork.none;

  static Stream<void> get changes => const Stream.empty();

  static Set<ModelFile> get awaitedFiles => const {};

  static Future<void> use(NoiseSuppression mode) async {}

  static bool get canSetGain => false;

  static void setGain(double gain) {}

  static void useSmallDpdfnet(bool small) {}

  static void callStarting() {}

  static void callEnded() {}

  static ({int count, Duration? downFor}) largeDpdfnetDrops() =>
      (count: 0, downFor: null);

  static void stepUpDpdfnet() {}

  static bool get canSilence => false;

  static void setSilenced(bool silenced) {}

  static void holdSilence() {}

  static void releaseSilence() {}

  static Future<void> forMicTest(
    NoiseSuppression mode, {
    required bool autoGain,
  }) async {}
}
