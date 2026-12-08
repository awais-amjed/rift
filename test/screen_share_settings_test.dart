import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/screen_share_settings.dart';
import 'package:rift/data/classes/server_limits.dart';
import 'package:rift/data/classes/share_encoding.dart';
import 'package:rift/src/rust/api/screenshare/types.dart';

void main() {
  group('ScreenShareSettings.codecFromName', () {
    test('maps every codec the picker offers', () {
      expect(ScreenShareSettings.codecFromName('VP8'), VideoCodec.vp8);
      expect(ScreenShareSettings.codecFromName('H264'), VideoCodec.h264);
      expect(ScreenShareSettings.codecFromName('VP9'), VideoCodec.vp9);
    });

    test('is not case sensitive', () {
      expect(ScreenShareSettings.codecFromName('vp8'), VideoCodec.vp8);
    });

    test('falls back to the default for a codec Rust cannot publish', () {
      expect(
        ScreenShareSettings.codecFromName('AV1'),
        ScreenShareSettings.defaultCodec,
      );
      expect(ScreenShareSettings.codecFromName(''), VideoCodec.vp9);
    });
  });

  group('ScreenShareSettings.listedSourceIndex', () {
    const picked = ScreenShareSettings(selectedVideoSourceIndex: 0);

    test('names the source picked from Rift\'s list', () {
      expect(picked.listedSourceIndex(picksInApp: true), 0);
    });

    // A Mac, or Linux under Wayland, asks the system's picker: an index kept
    // from a list shown earlier (an X11 session, an older build) names nothing
    // there, and Rust refused the share for it (Dec 1 2026).
    test('is none where the system\'s picker chooses', () {
      expect(picked.listedSourceIndex(picksInApp: false), isNull);
    });
  });

  test('the default settings round-trip through JSON with a usable codec', () {
    const settings = ScreenShareSettings();
    final restored = ScreenShareSettings.fromJson(settings.toJson());
    expect(restored.videoCodec, VideoCodec.vp9);
  });

  group('codec on a computer that encodes H264 only on the GPU', () {
    const gpu = {VideoCodec.h264};
    const none = <VideoCodec>{};

    VideoCodec send(ScreenShareSettings settings, Set<VideoCodec> codecs) =>
        settings.codecToSend(gpuOnlyH264: true, gpu: codecs);

    test('Auto follows the hardware', () {
      expect(send(const ScreenShareSettings(), gpu), VideoCodec.h264);
      expect(send(const ScreenShareSettings(), none), VideoCodec.vp9);
    });

    test('Auto keeps sharpness on VP9 even with a GPU encoder', () {
      const sharp = ScreenShareSettings(priority: SharePriority.sharpness);
      expect(send(sharp, gpu), VideoCodec.vp9);
      const balanced = ScreenShareSettings(priority: SharePriority.balanced);
      expect(send(balanced, gpu), VideoCodec.h264);
    });

    test('settings saved before there was a choice are Auto', () {
      final old = ScreenShareSettings.fromJson(const {'codec': 'VP9'});
      expect(old.codecChosen, isFalse);
      expect(send(old, gpu), VideoCodec.h264);
    });

    test('a codec changed from the old default before Auto stays picked', () {
      final old = ScreenShareSettings.fromJson(const {'codec': 'VP8'});
      expect(old.codecChosen, isTrue);
      expect(send(old, gpu), VideoCodec.vp8);
    });

    test('VP9 picked by hand stays VP9', () {
      const picked = ScreenShareSettings(codec: 'VP9', codecChosen: true);
      expect(send(picked, gpu), VideoCodec.vp9);
      final restored = ScreenShareSettings.fromJson(picked.toJson());
      expect(send(restored, gpu), VideoCodec.vp9);
    });

    test('a saved H264 with no GPU to encode it goes out as VP9', () {
      const picked = ScreenShareSettings(codec: 'H264', codecChosen: true);
      expect(send(picked, none), VideoCodec.vp9);
      expect(send(picked, gpu), VideoCodec.h264);
    });

    test('VP8 is kept either way', () {
      const picked = ScreenShareSettings(codec: 'VP8', codecChosen: true);
      expect(send(picked, gpu), VideoCodec.vp8);
      expect(send(picked, none), VideoCodec.vp8);
    });

    test('H264 is offered only where the GPU encodes it', () {
      expect(ScreenShareSettings.codecsOffered(gpuOnlyH264: true, gpu: none), [
        VideoCodec.vp8,
        VideoCodec.vp9,
      ]);
      expect(ScreenShareSettings.codecsOffered(gpuOnlyH264: true, gpu: gpu), [
        VideoCodec.vp8,
        VideoCodec.h264,
        VideoCodec.vp9,
      ]);
    });

    test('the choice survives picking a window', () {
      final settings =
          const ScreenShareSettings(
            codec: 'VP9',
            codecChosen: true,
          ).withVideoSource(
            const CaptureSource(
              index: 0,
              title: 'Game',
              appId: '',
              minimised: false,
              shared: false,
            ),
          );
      expect(settings.codecChosen, isTrue);
    });
  });

  group('codec elsewhere', () {
    test('Auto is VP9, since nothing says a GPU encodes H264', () {
      expect(
        const ScreenShareSettings().codecToSend(
          gpuOnlyH264: false,
          gpu: const {},
        ),
        VideoCodec.vp9,
      );
    });

    test('one picked by hand is sent as picked', () {
      const h264 = ScreenShareSettings(codec: 'H264', codecChosen: true);
      expect(
        h264.codecToSend(gpuOnlyH264: false, gpu: const {}),
        VideoCodec.h264,
      );
      expect(
        ScreenShareSettings.codecsOffered(gpuOnlyH264: false, gpu: const {}),
        [VideoCodec.vp8, VideoCodec.h264, VideoCodec.vp9],
      );
    });
  });

  group('120 fps', () {
    test('is offered up to 2K, whatever encodes it', () {
      expect(ScreenShareSettings.frameRatesAt(1080), [15, 30, 60, 120]);
      expect(ScreenShareSettings.frameRatesAt(1440), [15, 30, 60, 120]);
      expect(ScreenShareSettings.frameRatesAt(2160), [15, 30, 60]);
    });

    test('a picture too big for it goes out at 60, keeping the choice', () {
      const settings = ScreenShareSettings(resolution: 2160, fps: 120);
      expect(settings.fpsToSend, 60);
      expect(settings.copyWith(resolution: 1440).fpsToSend, 120);
    });

    test('lower rates go out as picked at any size', () {
      const settings = ScreenShareSettings(resolution: 2160, fps: 30);
      expect(settings.fpsToSend, 30);
    });

    test('Auto bitrate follows the rate sent, not the one picked', () {
      const settings = ScreenShareSettings(resolution: 2160, fps: 120);
      expect(
        settings.bitrateToSend(
          codec: VideoCodec.vp9,
          limits: const ServerLimits(),
        ),
        ShareEncoding.autoMbps(
          resolution: 2160,
          fps: 60,
          codec: VideoCodec.vp9,
        ),
      );
    });
  });

  group('bitrate', () {
    const open = ServerLimits();

    test('Auto follows the picture and the codec', () {
      const settings = ScreenShareSettings(resolution: 720, fps: 30);
      expect(
        settings.bitrateToSend(codec: VideoCodec.vp9, limits: open),
        ShareEncoding.autoMbps(resolution: 720, fps: 30, codec: VideoCodec.vp9),
      );
    });

    test('one picked by hand is sent as picked', () {
      const settings = ScreenShareSettings(bitrate: 4, bitrateChosen: true);
      expect(settings.bitrateToSend(codec: VideoCodec.h264, limits: open), 4);
    });

    test('neither goes over what the server allows', () {
      const capped = ServerLimits(maxShareMbps: 3);
      expect(
        const ScreenShareSettings().bitrateToSend(
          codec: VideoCodec.h264,
          limits: capped,
        ),
        3,
      );
      expect(
        const ScreenShareSettings(
          bitrate: 15,
          bitrateChosen: true,
        ).bitrateToSend(codec: VideoCodec.vp9, limits: capped),
        3,
      );
    });

    test('settings saved at the old default are Auto, others stay picked', () {
      expect(
        ScreenShareSettings.fromJson(const {'bitrate': 10}).bitrateChosen,
        isFalse,
      );
      expect(
        ScreenShareSettings.fromJson(const {'bitrate': 6}).bitrateChosen,
        isTrue,
      );
      const picked = ScreenShareSettings(bitrate: 10, bitrateChosen: true);
      expect(
        ScreenShareSettings.fromJson(picked.toJson()).bitrateChosen,
        isTrue,
      );
    });
  });

  group('advanced settings', () {
    test('start closed and are remembered open', () {
      expect(const ScreenShareSettings().showsAdvanced, isFalse);
      const open = ScreenShareSettings(showsAdvanced: true);
      expect(ScreenShareSettings.fromJson(open.toJson()).showsAdvanced, isTrue);
    });

    test('stay open after picking a window', () {
      final settings = const ScreenShareSettings(showsAdvanced: true)
          .withVideoSource(
            const CaptureSource(
              index: 0,
              title: 'Game',
              appId: '',
              minimised: false,
              shared: false,
            ),
          );
      expect(settings.showsAdvanced, isTrue);
    });
  });

  group('cursor', () {
    test('starts on Auto, and settings from before it get Auto', () {
      expect(const ScreenShareSettings().cursor, ShareCursor.auto);
      expect(
        ScreenShareSettings.fromJson(const {'fps': 30}).cursor,
        ShareCursor.auto,
      );
      expect(
        ScreenShareSettings.fromJson(const {'cursor': 'sometimes'}).cursor,
        ShareCursor.auto,
      );
    });

    test('is remembered across a restart and survives picking a window', () {
      const settings = ScreenShareSettings(cursor: ShareCursor.never);
      expect(
        ScreenShareSettings.fromJson(settings.toJson()).cursor,
        ShareCursor.never,
      );
      final picked = settings.withVideoSource(
        const CaptureSource(
          index: 0,
          title: 'Game',
          appId: '',
          minimised: false,
          shared: false,
        ),
      );
      expect(picked.cursor, ShareCursor.never);
    });
  });

  group('priority', () {
    test('starts on smoothness', () {
      expect(const ScreenShareSettings().priority, SharePriority.smoothness);
    });

    test('is remembered across a restart', () {
      const settings = ScreenShareSettings(priority: SharePriority.sharpness);
      final restored = ScreenShareSettings.fromJson(settings.toJson());
      expect(restored.priority, SharePriority.sharpness);
    });

    test('settings saved before it existed get the default', () {
      final restored = ScreenShareSettings.fromJson(const {'fps': 30});
      expect(restored.priority, SharePriority.smoothness);
      expect(restored.fps, 30);
    });

    test('a name this build does not know gets the default', () {
      expect(
        ScreenShareSettings.priorityFromName('motion'),
        SharePriority.smoothness,
      );
    });

    test('survives picking a window', () {
      final settings =
          const ScreenShareSettings(
            priority: SharePriority.balanced,
          ).withVideoSource(
            const CaptureSource(
              index: 0,
              title: 'Game',
              appId: '',
              minimised: false,
              shared: false,
            ),
          );
      expect(settings.priority, SharePriority.balanced);
    });
  });

  test('a picked window keeps its title across a restart', () {
    final settings = const ScreenShareSettings().withVideoSource(
      const CaptureSource(
        index: 2,
        title: 'Explorer',
        audioSourcePid: 10,
        appId: '',
        minimised: false,
        shared: false,
      ),
    );
    final restored = ScreenShareSettings.fromJson(settings.toJson());
    expect(restored.selectedVideoSourceTitle, 'Explorer');
    expect(restored.selectedVideoSourcePid, 10);
  });

  test("picking a window without a process drops the last one's", () {
    final settings = const ScreenShareSettings(selectedVideoSourcePid: 10)
        .withVideoSource(
          const CaptureSource(
            index: 0,
            title: 'Screen',
            appId: '',
            minimised: false,
            shared: false,
          ),
        );
    expect(settings.selectedVideoSourcePid, isNull);
  });

  group('H265', () {
    const both = {VideoCodec.h264, VideoCodec.h265};
    const h264Only = {VideoCodec.h264};
    const chosen = ScreenShareSettings(codec: 'H265', codecChosen: true);

    test('is read back by name', () {
      expect(ScreenShareSettings.codecFromName('H265'), VideoCodec.h265);
    });

    test('is offered only where the GPU encodes it', () {
      expect(
        ScreenShareSettings.codecsOffered(gpuOnlyH264: true, gpu: both),
        contains(VideoCodec.h265),
      );
      expect(
        ScreenShareSettings.codecsOffered(gpuOnlyH264: true, gpu: h264Only),
        isNot(contains(VideoCodec.h265)),
      );
    });

    test('is what Auto sends where the GPU encodes it', () {
      expect(
        const ScreenShareSettings().codecToSend(gpuOnlyH264: true, gpu: both),
        VideoCodec.h265,
      );
    });

    test('picked by hand goes out as the next best where it cannot', () {
      expect(chosen.codecToSend(gpuOnlyH264: true, gpu: both), VideoCodec.h265);
      expect(
        chosen.codecToSend(gpuOnlyH264: true, gpu: h264Only),
        VideoCodec.h264,
      );
      expect(
        chosen.codecToSend(gpuOnlyH264: true, gpu: const {}),
        VideoCodec.vp9,
      );
      expect(
        chosen.codecToSend(gpuOnlyH264: false, gpu: const {}),
        VideoCodec.vp9,
      );
    });
  });

  group('a share switched to another source', () {
    const running = ScreenShareSettings(
      resolution: 1440,
      fps: 120,
      captureFullScreen: false,
      selectedVideoSourceIndex: 0,
      selectedVideoSourcePid: 5,
      selectedVideoSourceTitle: 'Game',
      selectedVideoSourceAppId: 'game',
    );
    const picked = ScreenShareSettings(
      resolution: 720,
      fps: 30,
      captureFullScreen: true,
      selectedVideoSourceIndex: 1,
      selectedVideoSourceTitle: 'Screen 2',
    );

    test('takes the picked source', () {
      final now = running.withSourceOf(picked);
      expect(now.captureFullScreen, isTrue);
      expect(now.selectedVideoSourceIndex, 1);
      expect(now.selectedVideoSourceTitle, 'Screen 2');
    });

    test('drops what the old source had and the new one has not', () {
      final now = running.withSourceOf(picked);
      expect(now.selectedVideoSourcePid, isNull);
      expect(now.selectedVideoSourceAppId, isNull);
    });

    test('keeps the quality it is running at', () {
      final now = running.withSourceOf(picked);
      expect(now.resolution, 1440);
      expect(now.fps, 120);
    });
  });

  group('showWhatIShare (#24)', () {
    test('is on by default and when an older save lacks it', () {
      expect(const ScreenShareSettings().showWhatIShare, isTrue);
      expect(ScreenShareSettings.fromJson(const {}).showWhatIShare, isTrue);
    });

    test('off survives a round trip', () {
      final off = const ScreenShareSettings().copyWith(showWhatIShare: false);
      final back = ScreenShareSettings.fromJson(off.toJson());
      expect(back.showWhatIShare, isFalse);
      expect(back, off);
      expect(off, isNot(const ScreenShareSettings()));
    });
  });
}
