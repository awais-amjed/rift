import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../src/rust/api/audio_endpoints.dart';
import '../helper_methods.dart';
import 'host_platform.dart';

/// Re-exported so callers reading formats through [AudioDevices] don't have to
/// reach into the generated bridge themselves.
export '../../src/rust/api/audio_endpoints.dart' show AudioEndpoint;

/// Over the helper budget and one job: the saved audio devices, read and
/// applied on each platform.
///
/// Reading and applying the saved audio device choices.
///
/// This used to live entirely inside the settings section, which meant a saved
/// device was applied when that screen was opened and at no other time: start
/// the app, join a call, never visit settings, and the choice was ignored.
/// [applySaved] now runs as part of joining a channel, which is both the first
/// moment it can work and every moment it needs to.
class AudioDevices {
  const AudioDevices._();

  /// The inputs a person can pick, as WebRTC lists them.
  static Future<List<MediaDevice>> inputs() async =>
      _pickable(await _listed('audioinput'));

  /// The outputs a person can pick, as WebRTC lists them.
  static Future<List<MediaDevice>> outputs() async =>
      _pickable(await _listed('audiooutput'));

  static Future<List<MediaDevice>> _listed(String kind) =>
      Hardware.instance.enumerateDevices(type: kind);

  /// [devices] without WebRTC's own "default" entry, where it lists one
  /// ([HostPlatform.listsDefaultAudioDevice]). That entry is what "System
  /// default" selects, and listed beside it as well it read as a device of
  /// its own, named after whichever one happened to be the default.
  static List<MediaDevice> _pickable(List<MediaDevice> devices) =>
      devices.where((device) => !_isDefaultEntry(device)).toList();

  static bool _isDefaultEntry(MediaDevice device) =>
      HostPlatform.listsDefaultAudioDevice &&
      namesDefaultEntry(device.deviceId);

  /// Whether [deviceId] is WebRTC's default entry. Its PulseAudio module
  /// names that entry "default: " plus the default device's description, and
  /// gives no device an id of its own; its Mac module gives it the id
  /// "default", and every other device its CoreAudio UID.
  @visibleForTesting
  static bool namesDefaultEntry(String deviceId) =>
      deviceId == 'default' || deviceId.startsWith('default: ');

  /// Both lists.
  ///
  /// Audio devices are not enumerated by the operating system here but by
  /// WebRTC's audio device module: the plugin walks `RecordingDevices()` and
  /// `PlayoutDevices()` and reports what they return. Both refuse to answer
  /// until that module has been initialised, and return -1, which the plugin
  /// loops zero times over.
  ///
  /// When that happens differs by platform. On Linux the libwebrtc shipped
  /// since m150 initialises the module as soon as the plugin makes its
  /// factory, so both lists come back with no call up — but only until the
  /// first call ends: closing the last peer connection terminates the voice
  /// engine and the module with it, and nothing starts them again before the
  /// next call (both measured Oct 2 2026). On Windows they were empty until a
  /// channel was joined when the pickers were last fixed there (Oct 1 2026).
  /// Whenever WebRTC lists nothing, the pickers read the system instead —
  /// see [choices].
  static Future<({List<MediaDevice> inputs, List<MediaDevice> outputs})>
  load() async => (inputs: await inputs(), outputs: await outputs());

  /// Fires when an audio device comes or goes, or the system default
  /// changes.
  ///
  /// WebRTC reports that through `Hardware.onDeviceChange`, but not on
  /// Linux, where its device observer is not implemented, and on Windows not
  /// the default changing. There a watcher in the Rust library reports it
  /// instead ([HostPlatform.watchesAudioDevicesItself]): PulseAudio's events
  /// on Linux, Windows' endpoint notifications on Windows, CoreAudio's on the
  /// Mac. One watcher serves
  /// the whole process, started on first listen. On Linux it reaches for the
  /// sound server again if that restarts; one that could not be reached at
  /// all is tried again by the next listen.
  static Stream<void> get changes {
    if (!HostPlatform.watchesAudioDevicesItself) {
      return Hardware.instance.onDeviceChange.stream;
    }
    return _ownChanges ??= audioDeviceChanges()
        .handleError((Object e) {
          HelperMethods.printDebug('[AudioDevices] device watch ended: $e');
        })
        .transform(
          StreamTransformer<void, void>.fromHandlers(
            handleDone: (sink) {
              _ownChanges = null;
              sink.close();
            },
          ),
        )
        .asBroadcastStream();
  }

  static Stream<void>? _ownChanges;

  /// What the pickers offer, and whether a pick can be put in force now.
  ///
  /// Whenever WebRTC lists devices ([load]) the pickers offer its list, and a
  /// pick applies at once. Where it lists nothing — outside a call on
  /// Windows, and on Linux once a call has ended — the list comes from the
  /// system itself, under the ids WebRTC gives the same devices: the endpoint
  /// id on Windows, the description on Linux (PulseAudio, through the Rust
  /// library), the UID on the Mac (CoreAudio, likewise). There a pick is only saved, and the next join applies it
  /// ([applySaved]) — the device module it would go to is not running.
  static Future<
    ({List<MediaDevice> inputs, List<MediaDevice> outputs, bool live})
  >
  choices() async {
    final live = await load();
    if (kIsWeb || live.inputs.isNotEmpty || live.outputs.isNotEmpty) {
      return (inputs: live.inputs, outputs: live.outputs, live: true);
    }
    return (
      inputs: _asDevices(await listInputEndpoints(), 'audioinput'),
      outputs: _asDevices(await listOutputEndpoints(), 'audiooutput'),
      live: false,
    );
  }

  static List<MediaDevice> _asDevices(
    List<AudioEndpoint> endpoints,
    String kind,
  ) => [
    for (final endpoint in endpoints)
      MediaDevice(endpoint.deviceId, endpoint.name, kind, null),
  ];

  /// Windows' own account of each render endpoint, keyed by device id.
  ///
  /// Empty off Windows and when the probe fails, which callers must read as
  /// "nothing known" rather than "nothing supported". Never asked on the web,
  /// which has no Rust library to ask: the call throws there, and took the
  /// whole device list down with it.
  static Future<Map<String, AudioEndpoint>> outputEndpointFormats() async =>
      kIsWeb ? const {} : _byDeviceId(await listOutputEndpoints());

  /// Windows' own account of each capture endpoint. See
  /// [outputEndpointFormats].
  static Future<Map<String, AudioEndpoint>> inputEndpointFormats() async =>
      kIsWeb ? const {} : _byDeviceId(await listInputEndpoints());

  static Map<String, AudioEndpoint> _byDeviceId(List<AudioEndpoint> endpoints) {
    return {for (final endpoint in endpoints) endpoint.deviceId: endpoint};
  }

  /// The format of an endpoint the device module cannot open, or null when it
  /// can — or when nothing is known about it.
  ///
  /// Selecting an endpoint that fails to open does not just lose that device:
  /// playout stops and is not started again, and the device module will only
  /// restart it on a later switch if it was still playing, which it isn't. So
  /// the call stays silent through every subsequent choice until it is
  /// rejoined. That is worth refusing a device over.
  ///
  /// Whether it can is Windows' answer to the module's own question
  /// ([AudioEndpoint.opens]), not a guess from the mix format: the module asks
  /// for 16-bit PCM in mono or stereo at six rates, and inside Rift's process
  /// a stereo laptop speaker reported an 8 channel mix while the module played
  /// through it, so the guess refused a working default device. The mix format
  /// is still what the message names.
  static String? unusableFormat(AudioEndpoint? endpoint) {
    if (endpoint == null || endpoint.opens) return null;
    return '${endpoint.channels} channel ${_kHz(endpoint.sampleRate)}';
  }

  /// The format that stops [device] being opened, or null when it can be — or
  /// when Windows tells us nothing about it. Reads the endpoint list itself,
  /// for callers that don't already hold one.
  static Future<String?> unusableFormatFor(
    MediaDevice device, {
    required bool isInput,
  }) async {
    final formats = isInput
        ? await inputEndpointFormats()
        : await outputEndpointFormats();
    return unusableFormat(formats[device.deviceId]);
  }

  static String _kHz(int sampleRate) {
    final kHz = sampleRate / 1000;
    final text = kHz == kHz.roundToDouble()
        ? kHz.toStringAsFixed(0)
        : kHz.toStringAsFixed(1);
    return '$text kHz';
  }

  /// The device in WebRTC's list that "System default" selects, or null when
  /// that cannot be known: whenever WebRTC lists nothing (see [load]), or
  /// with no default device at all. On the web it is the empty id, which the
  /// browser reads as its default for both the mic and the speakers.
  ///
  /// "System default" needs this because the plugin can only point WebRTC's
  /// device module at a device in its list. Leaving the choice alone does not
  /// mean the default: the module keeps whatever it was last given for the
  /// life of the process, so picking a device and then "System default" left
  /// the call on the device just un-picked.
  ///
  /// On Linux it is WebRTC's own default entry, which opens no device by name
  /// and so follows the system default as it changes (verified Oct 2 2026:
  /// changing the default mic and speaker in GNOME moved a running call with
  /// them). The Mac's is the same kind of entry (verified Dec 5 2026: the call
  /// followed the default output as it moved). On Windows it is the endpoint Windows names as the default now,
  /// matched by id, and a later change there is followed by the call itself
  /// ([movedTo], `LiveKitCubit`).
  static Future<MediaDevice?> systemDefault({required bool isInput}) async {
    if (kIsWeb) {
      return MediaDevice(
        '',
        'System default',
        isInput ? 'audioinput' : 'audiooutput',
        null,
      );
    }
    if (HostPlatform.listsDefaultAudioDevice) {
      final listed = await _listed(isInput ? 'audioinput' : 'audiooutput');
      return listed.cast<MediaDevice?>().firstWhere(
        (device) => _isDefaultEntry(device!),
        orElse: () => null,
      );
    }
    final id = isInput
        ? await defaultInputEndpoint()
        : await defaultOutputEndpoint();
    if (id == null) return null;
    return byId(isInput ? await inputs() : await outputs(), id);
  }

  /// The id the mic test should open: the saved input, else Windows' default,
  /// else null — the system default, wherever the test reads the device
  /// itself ([HostPlatform.micTestReadsDevice]).
  ///
  /// For the mic test outside a call, where there is no [applySaved] result
  /// to read.
  ///
  /// A saved input that is no longer listed counts as no choice, as it does
  /// in the picker, which shows "System default" for it. The test used to
  /// open the saved id regardless, so with a headset unplugged it failed with
  /// "Could not access the microphone" under a picker naming the default.
  static Future<String?> preferredInputId(String? savedId) async {
    if (savedId != null && byId((await choices()).inputs, savedId) != null) {
      return savedId;
    }
    return kIsWeb ? null : defaultInputEndpoint();
  }

  /// Puts [device] in force for the call, through [room] while there is
  /// one.
  ///
  /// On the web the room is the only way there: each voice plays in an
  /// element of its own, which the room moves to the speakers picked, along
  /// with the voices arriving after; [Hardware] does nothing there. Elsewhere
  /// the room goes on to the same device module [Hardware] does. A mic is
  /// named on every track made afterwards instead ([applySaved]).
  static Future<void> select(
    MediaDevice device, {
    required bool isInput,
    Room? room,
  }) async {
    if (isInput) return Hardware.instance.selectAudioInput(device);
    if (room != null) {
      await room.setAudioOutputDevice(device);
    } else {
      await Hardware.instance.selectAudioOutput(device);
    }
    outputInForce = device.deviceId;
  }

  /// The output the device module was last given, by [select]: one for the
  /// whole process, as the module's own choice is. What [movedTo] holds the
  /// choice against, since the settings picker moves the call as well as a
  /// join does.
  static String? outputInForce;

  /// Where the call's input or output should be now, when that is not where
  /// it is ([inForce]): the device [chosenId] names while it is listed, else
  /// the system default ([systemDefault]), as [applySaved] puts it on joining.
  /// Null when the call is already there, or there is nowhere to go — no
  /// default, or one the device module cannot open.
  ///
  /// Asked on every device change during a call on Windows
  /// ([HostPlatform.followsDefaultAudioDeviceByHand]), where the module stays
  /// on the endpoint it was given. Without it, a headset Windows made the
  /// default mid-call played nothing of the call, while a share watched after
  /// it played there, its player opening the default anew (Windows 10 VM,
  /// Nov 29 2026, two separate outputs). It also carries the call to the
  /// default when the chosen device is unplugged, and back once it returns.
  static Future<MediaDevice?> movedTo({
    required String? chosenId,
    required String? inForce,
    required bool isInput,
  }) async {
    final listed = isInput ? await inputs() : await outputs();
    final chosen = byId(listed, chosenId);
    final target = chosen ?? await systemDefault(isInput: isInput);
    final id = moveTarget(now: target?.deviceId, inForce: inForce);
    if (id == null || target == null) return null;
    if (!await _isUsable(target, isInput: isInput)) return null;
    return target;
  }

  /// The id the call should move to: [now], unless it is already there or
  /// there is nothing to move to.
  @visibleForTesting
  static String? moveTarget({required String? now, required String? inForce}) =>
      now == null || now == inForce ? null : now;

  /// Applies the saved devices — or, where nothing is saved or the saved one
  /// is no longer listed, the system default ([systemDefault]) — and reports
  /// what it moved: the input by id, since every mic track made afterwards
  /// has to name it.
  ///
  /// A saved device that is gone gets the default as the picker shows it
  /// ("System default"), and as the mic test opens it ([preferredInputId]).
  /// Doing nothing instead left the device module where it was: on Windows,
  /// the first call of a run with the saved headset unplugged recorded from
  /// the first-listed input, not Windows' default, and a later call stayed on
  /// whatever the module last had.
  ///
  /// **Call this only once a call is up.** Everything here goes through the
  /// same device module [load] describes, so before a room is connected there
  /// may be nothing to enumerate and nothing to select (on Windows there is
  /// not) — this would run to completion having done nothing. It was called from app startup for
  /// exactly that reason once, on the argument that the choice should be in
  /// place "before any call can open a device", which is the one moment it
  /// cannot be.
  ///
  /// A saved id outlives the machine it was chosen on — headsets get
  /// unplugged, and Windows is free to renumber what is left — so an id that
  /// is no longer present is never forced onto whatever now sits in its place.
  /// It stays saved, and is used again once the device is back.
  ///
  /// A device the device module cannot open is skipped here too, not only when
  /// picked by hand: applying one stops playout for the rest of the session,
  /// and a saved id is applied on every join, so the one place it must not
  /// happen unattended is this one. The device stays saved — its format may
  /// well be fixed by the time it is next read.
  ///
  /// The input has to be named again on every mic track because the plugin's
  /// `getUserMedia` resets the device module to the *first* listed input
  /// whenever a track is made without one, on Linux and Windows. (On the Mac
  /// the pick goes to the plugin's call route instead, which no track resets.) Selecting the device here alone
  /// therefore lasted only until the next mute, rejoin or rebuild — which is
  /// immediately, since the track a room raises on connect predates this.
  ///
  /// Throws if the platform refuses a device that does exist. Callers are
  /// expected to say so rather than swallow it: a failed switch is silent
  /// otherwise, and silence here sounds exactly like a dead output.
  static Future<({String? input, bool output})> applySaved({
    String? inputId,
    String? outputId,
    Room? room,
  }) async {
    String? appliedInput;
    var appliedOutput = false;
    final input =
        byId(await inputs(), inputId) ?? await systemDefault(isInput: true);
    if (input != null && await _isUsable(input, isInput: true)) {
      await select(input, isInput: true, room: room);
      appliedInput = input.deviceId;
    }
    final output =
        byId(await outputs(), outputId) ?? await systemDefault(isInput: false);
    if (output != null && await _isUsable(output, isInput: false)) {
      await select(output, isInput: false, room: room);
      appliedOutput = true;
    }
    return (input: appliedInput, output: appliedOutput);
  }

  static Future<bool> _isUsable(
    MediaDevice device, {
    required bool isInput,
  }) async {
    final format = await unusableFormatFor(device, isInput: isInput);
    if (format == null) return true;
    HelperMethods.printDebug(
      '[AudioDevices] not applying saved ${isInput ? 'input' : 'output'} '
      '"${labelOf(device)}": Windows runs it at $format',
    );
    return false;
  }

  /// The device with this id, or null.
  ///
  /// There is deliberately no "or the first one" fallback. That turned an id
  /// the list does not hold into a silent switch to an unrelated device, which
  /// is worse than doing nothing and much harder to notice.
  static MediaDevice? byId(List<MediaDevice> devices, String? deviceId) {
    if (deviceId == null) return null;
    return devices.cast<MediaDevice?>().firstWhere(
      (d) => d?.deviceId == deviceId,
      orElse: () => null,
    );
  }

  /// Where an output named [deviceId] plays: that device while it is in
  /// [devices], or null — the system default — when it is not, which is
  /// where joining a call puts it too ([applySaved]).
  static String? playableOutput(List<MediaDevice> devices, String? deviceId) =>
      byId(devices, deviceId) == null ? null : deviceId;

  /// A device's name, or a stand-in. Labels come back empty when the platform
  /// has not granted microphone permission yet.
  static String labelOf(MediaDevice device) =>
      device.label.isEmpty ? 'Unknown' : device.label;
}
