// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_cubit.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

AppState _$AppStateFromJson(Map<String, dynamic> json) => AppState(
  sidebarOpen: json['sidebarOpen'] as bool? ?? true,
  audioEnabled: json['audioEnabled'] as bool? ?? true,
  videoEnabled: json['videoEnabled'] as bool? ?? false,
  pushToTalkEnabled: json['pushToTalkEnabled'] as bool? ?? false,
  pushToTalkKeyId: (json['pushToTalkKeyId'] as num?)?.toInt(),
  pushToTalkKeyLabel: json['pushToTalkKeyLabel'] as String?,
  callShortcuts: json['callShortcuts'] == null
      ? const CallShortcuts()
      : CallShortcuts.fromJson(json['callShortcuts'] as Map<String, dynamic>),
  clippingEnabled: json['clippingEnabled'] as bool? ?? false,
  clipSeconds: (json['clipSeconds'] as num?)?.toInt() ?? 60,
  clipIncludeMic: json['clipIncludeMic'] as bool? ?? false,
  desktopShortcutsGranted:
      (json['desktopShortcutsGranted'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  desktopShortcutsRefused:
      (json['desktopShortcutsRefused'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  titleBarVisible: json['titleBarVisible'] as bool? ?? true,
  screenShareSettings: json['screenShareSettings'] == null
      ? const ScreenShareSettings()
      : ScreenShareSettings.fromJson(
          json['screenShareSettings'] as Map<String, dynamic>,
        ),
  participantSettings:
      (json['participantSettings'] as Map<String, dynamic>?)?.map(
        (k, e) =>
            MapEntry(k, ParticipantSetting.fromJson(e as Map<String, dynamic>)),
      ) ??
      const {},
  voiceHiddenFrom:
      (json['voiceHiddenFrom'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  windowWidth: (json['windowWidth'] as num?)?.toDouble(),
  windowHeight: (json['windowHeight'] as num?)?.toDouble(),
  windowX: (json['windowX'] as num?)?.toDouble(),
  windowY: (json['windowY'] as num?)?.toDouble(),
  askBeforeVoiceSwitch: json['askBeforeVoiceSwitch'] as bool? ?? true,
  showDuckingHint: json['showDuckingHint'] as bool? ?? true,
  showPlaying: json['showPlaying'] as bool? ?? false,
  playingReach: json['playingReach'] == null
      ? PlayingReach.all
      : PlayingReach.fromJson(json['playingReach']),
  playingHiddenOn:
      (json['playingHiddenOn'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  playingOnlyOn:
      (json['playingOnlyOn'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  verifiedCodes:
      (json['verifiedCodes'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as String),
      ) ??
      const {},
  seenKeys:
      (json['seenKeys'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, SeenKey.fromJson(e as Map<String, dynamic>)),
      ) ??
      const {},
  statsOverlayPinned: json['statsOverlayPinned'] as bool? ?? false,
  showStreamStats: json['showStreamStats'] as bool? ?? false,
  streamPipCorner:
      $enumDecodeNullable(_$StreamPipCornerEnumMap, json['streamPipCorner']) ??
      StreamPipCorner.bottomRight,
  streamPipHidden: json['streamPipHidden'] as bool? ?? false,
  streamPipScale: (json['streamPipScale'] as num?)?.toDouble() ?? 0.2,
  callPipCorner:
      $enumDecodeNullable(_$StreamPipCornerEnumMap, json['callPipCorner']) ??
      StreamPipCorner.bottomRight,
  callPipWidth: (json['callPipWidth'] as num?)?.toDouble() ?? 320,
  sensitiveContentMode:
      $enumDecodeNullable(
        _$SensitiveContentModeEnumMap,
        json['sensitiveContentMode'],
      ) ??
      SensitiveContentMode.blur,
  linkPreviewsEnabled: json['linkPreviewsEnabled'] as bool? ?? true,
  searchLevel: json['searchLevel'] == null
      ? SearchLevel.fifty
      : SearchLevel.fromJson(json['searchLevel']),
  searchPausesInCalls: json['searchPausesInCalls'] as bool? ?? false,
  searchPausesInGames: json['searchPausesInGames'] as bool? ?? true,
  searchPausesOnMobileData: json['searchPausesOnMobileData'] as bool? ?? true,
  showOfflineChip: json['showOfflineChip'] as bool? ?? true,
  gpuScreenCapture: json['gpuScreenCapture'] as bool? ?? true,
  betaUpdates: json['betaUpdates'] as bool?,
  addToAppMenu: json['addToAppMenu'] as bool?,
  launchAtLogin: json['launchAtLogin'] as bool?,
  startMinimized: json['startMinimized'] as bool? ?? false,
  outputDeviceId: json['outputDeviceId'] as String?,
  inputDeviceId: json['inputDeviceId'] as String?,
  soundOutputs: json['soundOutputs'] == null
      ? const SoundOutputs()
      : SoundOutputs.fromJson(json['soundOutputs'] as Map<String, dynamic>),
  deadPlayers: json['deadPlayers'] == null
      ? const DeadPlayerSettings()
      : DeadPlayerSettings.fromJson(
          json['deadPlayers'] as Map<String, dynamic>,
        ),
  outputVolume: (json['outputVolume'] as num?)?.toDouble() ?? 1.0,
  inputVolume: (json['inputVolume'] as num?)?.toDouble() ?? 1.0,
  noiseSuppression: json['noiseSuppression'] == null
      ? NoiseSuppression.dpdfnet
      : NoiseSuppression.fromJson(json['noiseSuppression']),
  dpdfnetSmall: json['dpdfnetSmall'] as bool? ?? false,
  echoCancellation: json['echoCancellation'] as bool? ?? true,
  autoGainControl: json['autoGainControl'] as bool? ?? true,
  recentEmojis:
      (json['recentEmojis'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  audioAppsHeard:
      (json['audioAppsHeard'] as List<dynamic>?)
          ?.map((e) => AudioAppHeard.fromJson(e as Map<String, dynamic>))
          .toList() ??
      const [],
  callToResume: json['callToResume'] == null
      ? null
      : CallToResume.fromJson(json['callToResume'] as Map<String, dynamic>),
  soundboardMuted: json['soundboardMuted'] as bool? ?? false,
  soundboardVolume: (json['soundboardVolume'] as num?)?.toDouble() ?? 0.6,
  chatVideoVolume: (json['chatVideoVolume'] as num?)?.toDouble() ?? 1.0,
  chatVideoMuted: json['chatVideoMuted'] as bool? ?? false,
  appSounds:
      (json['appSounds'] as Map<String, dynamic>?)?.map(
        (k, e) =>
            MapEntry(k, ParticipantSetting.fromJson(e as Map<String, dynamic>)),
      ) ??
      const {},
  membersSidebarOpen: json['membersSidebarOpen'] as bool? ?? true,
  sidebarWidth: (json['sidebarWidth'] as num?)?.toDouble() ?? K.sidebarWidth,
  membersSidebarWidth:
      (json['membersSidebarWidth'] as num?)?.toDouble() ??
      K.membersSidebarWidth,
  dmCallStageShare:
      (json['dmCallStageShare'] as num?)?.toDouble() ?? K.dmCallStageShare,
);

Map<String, dynamic> _$AppStateToJson(AppState instance) => <String, dynamic>{
  'sidebarOpen': instance.sidebarOpen,
  'audioEnabled': instance.audioEnabled,
  'videoEnabled': instance.videoEnabled,
  'pushToTalkEnabled': instance.pushToTalkEnabled,
  'pushToTalkKeyId': instance.pushToTalkKeyId,
  'pushToTalkKeyLabel': instance.pushToTalkKeyLabel,
  'callShortcuts': instance.callShortcuts.toJson(),
  'clippingEnabled': instance.clippingEnabled,
  'clipSeconds': instance.clipSeconds,
  'clipIncludeMic': instance.clipIncludeMic,
  'desktopShortcutsGranted': instance.desktopShortcutsGranted,
  'desktopShortcutsRefused': instance.desktopShortcutsRefused,
  'titleBarVisible': instance.titleBarVisible,
  'screenShareSettings': instance.screenShareSettings.toJson(),
  'participantSettings': instance.participantSettings.map(
    (k, e) => MapEntry(k, e.toJson()),
  ),
  'windowWidth': instance.windowWidth,
  'windowHeight': instance.windowHeight,
  'windowX': instance.windowX,
  'windowY': instance.windowY,
  'askBeforeVoiceSwitch': instance.askBeforeVoiceSwitch,
  'showDuckingHint': instance.showDuckingHint,
  'showPlaying': instance.showPlaying,
  'playingReach': instance.playingReach.toJson(),
  'playingHiddenOn': instance.playingHiddenOn,
  'playingOnlyOn': instance.playingOnlyOn,
  'statsOverlayPinned': instance.statsOverlayPinned,
  'showStreamStats': instance.showStreamStats,
  'streamPipCorner': _$StreamPipCornerEnumMap[instance.streamPipCorner]!,
  'streamPipHidden': instance.streamPipHidden,
  'streamPipScale': instance.streamPipScale,
  'callPipCorner': _$StreamPipCornerEnumMap[instance.callPipCorner]!,
  'callPipWidth': instance.callPipWidth,
  'sensitiveContentMode':
      _$SensitiveContentModeEnumMap[instance.sensitiveContentMode]!,
  'linkPreviewsEnabled': instance.linkPreviewsEnabled,
  'searchLevel': instance.searchLevel.toJson(),
  'searchPausesInCalls': instance.searchPausesInCalls,
  'searchPausesInGames': instance.searchPausesInGames,
  'searchPausesOnMobileData': instance.searchPausesOnMobileData,
  'showOfflineChip': instance.showOfflineChip,
  'gpuScreenCapture': instance.gpuScreenCapture,
  'betaUpdates': instance.betaUpdates,
  'addToAppMenu': instance.addToAppMenu,
  'launchAtLogin': instance.launchAtLogin,
  'startMinimized': instance.startMinimized,
  'membersSidebarOpen': instance.membersSidebarOpen,
  'sidebarWidth': instance.sidebarWidth,
  'membersSidebarWidth': instance.membersSidebarWidth,
  'dmCallStageShare': instance.dmCallStageShare,
  'outputDeviceId': instance.outputDeviceId,
  'inputDeviceId': instance.inputDeviceId,
  'soundOutputs': instance.soundOutputs.toJson(),
  'deadPlayers': instance.deadPlayers.toJson(),
  'outputVolume': instance.outputVolume,
  'inputVolume': instance.inputVolume,
  'noiseSuppression': instance.noiseSuppression.toJson(),
  'dpdfnetSmall': instance.dpdfnetSmall,
  'echoCancellation': instance.echoCancellation,
  'autoGainControl': instance.autoGainControl,
  'soundboardMuted': instance.soundboardMuted,
  'soundboardVolume': instance.soundboardVolume,
  'chatVideoVolume': instance.chatVideoVolume,
  'chatVideoMuted': instance.chatVideoMuted,
  'appSounds': instance.appSounds.map((k, e) => MapEntry(k, e.toJson())),
  'voiceHiddenFrom': instance.voiceHiddenFrom,
  'verifiedCodes': instance.verifiedCodes,
  'seenKeys': instance.seenKeys.map((k, e) => MapEntry(k, e.toJson())),
  'recentEmojis': instance.recentEmojis,
  'audioAppsHeard': instance.audioAppsHeard.map((e) => e.toJson()).toList(),
  'callToResume': instance.callToResume?.toJson(),
};

const _$StreamPipCornerEnumMap = {
  StreamPipCorner.topLeft: 'topLeft',
  StreamPipCorner.topRight: 'topRight',
  StreamPipCorner.bottomLeft: 'bottomLeft',
  StreamPipCorner.bottomRight: 'bottomRight',
};

const _$SensitiveContentModeEnumMap = {
  SensitiveContentMode.off: 'off',
  SensitiveContentMode.blur: 'blur',
  SensitiveContentMode.hide: 'hide',
};
