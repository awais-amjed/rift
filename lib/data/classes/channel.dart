import 'package:equatable/equatable.dart';

import '../enums/channel_type.dart';

/// One text or voice channel as the server lists it, with the per-channel
/// overrides that inherit from the server when null.
class Channel extends Equatable {
  final String id;
  final String name;
  final ChannelType channelType;

  /// Delete messages in this channel older than this many days.
  ///
  /// Null is not "keep forever" — it is **inherit**, meaning the server's
  /// `messageRetentionDays` applies. A channel opts out of a server-wide sweep
  /// by setting this to `ServerLimits.unlimited` (0), which is a different
  /// answer from never having set it.
  ///
  /// Voice channels carry this and ignore it; they have no messages.
  final int? retentionDays;

  /// Keep at most this many messages in this channel, newest first. Null
  /// inherits the server's `messageHistoryCap`; 0 explicitly means no cap.
  final int? historyCap;

  /// Whether members' devices drop what retention removed here, rather than
  /// keeping it as "only on this device". Null inherits the server's
  /// `ServerLimits.devicesFollowRetention`.
  final bool? devicesFollowRetention;

  /// Visible only to its members (`channel_members`, or a role granted access).
  ///
  /// Not a display flag. A private channel's key is sealed to a list of people,
  /// so this is the one channel property that is arithmetic rather than a rule
  /// — see ARCHITECTURE.md §4. A client that got it wrong would draw a lock on
  /// a public room, not open a private one.
  final bool isPrivate;

  /// False when a channel manager turned encryption off: members then post
  /// messages the server can read, and the channel's key never changes, which
  /// is what makes a channel of tens of thousands affordable. Only ever false
  /// on a public text channel (`set_channel_encrypted`). The header and the
  /// composer say so, in place of a badge on every message.
  ///
  /// The server's database is what refuses it elsewhere, and whoever runs the
  /// database can skip that. So the client holds the same line itself: a
  /// private channel, or a voice one, is encrypted whatever the server says,
  /// and nothing typed there goes out in the clear.
  final bool isEncrypted;

  /// Whether we hold this private channel's own manage seat
  /// (`channel_members.can_manage`) — whoever made it, and whoever they
  /// handed it to. Meaningless on a public channel, where managing is the
  /// server-wide permission; the menu asks [ServerPermission] there.
  ///
  /// It is on the channel rather than looked up by the menu because the
  /// server's delete policy asks about this seat, and a
  /// menu that did not know about it offered the creator of a room no way to
  /// end it.
  final bool canManage;

  /// Which LiveKit node a call here is pinned to, or null for automatic.
  ///
  /// The *preference*. [voiceNodeId] is where a call actually is, and the two
  /// disagree whenever this was changed while somebody was in the room — a
  /// room cannot move once it exists, so the pin takes effect on the next
  /// call rather than this one.
  final String? livekitNodeId;

  /// Which node this channel's call is on right now, or null when nobody is
  /// in it. Decided by whoever opened the call; see [LiveKitNode].
  final String? voiceNodeId;

  /// What we may do in this channel (`my_permissions`): the server's bits with
  /// the channel's overrides applied (`channel_overrides`). Null from a server
  /// that predates them, where the server's bits are the answer. Read through
  /// `UserPermissions.inChannel`, never on its own.
  final int? myPermissions;

  const Channel({
    required this.id,
    required this.name,
    required this.channelType,
    this.retentionDays,
    this.historyCap,
    this.devicesFollowRetention,
    this.isPrivate = false,
    bool isEncrypted = true,
    this.canManage = false,
    this.livekitNodeId,
    this.voiceNodeId,
    this.myPermissions,
  }) : isEncrypted =
           isEncrypted || isPrivate || channelType != ChannelType.text;

  /// Whether this channel holds messages at all, and so whether the retention
  /// settings mean anything for it.
  bool get hasMessages => channelType == ChannelType.text;

  /// The channel as a sentence names it: `#general` for a text channel, the
  /// bare name for a voice one, which has no `#` anywhere else either.
  String get label => hasMessages ? '#$name' : name;

  factory Channel.fromJson(Map<String, dynamic> json) {
    return Channel(
      id: json['id'] as String,
      name: json['name'] as String,
      channelType: ChannelType.fromString(
        json['channel_type'] as String? ?? 'text',
      ),
      retentionDays: (json['retention_days'] as num?)?.toInt(),
      historyCap: (json['history_cap'] as num?)?.toInt(),
      devicesFollowRetention: json['devices_follow_retention'] as bool?,
      isPrivate: json['is_private'] == true,
      isEncrypted: json['is_encrypted'] != false,
      canManage: json['can_manage'] == true,
      livekitNodeId: json['livekit_node_id'] as String?,
      voiceNodeId: json['voice_node_id'] as String?,
      myPermissions: (json['my_permissions'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'channel_type': channelType.toJson(),
    'retention_days': retentionDays,
    'history_cap': historyCap,
    'devices_follow_retention': devicesFollowRetention,
    'is_private': isPrivate,
    'is_encrypted': isEncrypted,
    'can_manage': canManage,
    'livekit_node_id': livekitNodeId,
    'voice_node_id': voiceNodeId,
    'my_permissions': myPermissions,
  };

  @override
  List<Object?> get props => [
    id,
    name,
    channelType,
    retentionDays,
    historyCap,
    devicesFollowRetention,
    isPrivate,
    isEncrypted,
    canManage,
    livekitNodeId,
    voiceNodeId,
    myPermissions,
  ];
}
