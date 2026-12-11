/// The columns a channel update writes, built apart from the request so the
/// rules about what is sent can be tested.
///
/// Each override is three-valued: omitted leaves the column alone, a value
/// sets it, and the matching `clear…` flag writes NULL to go back to the
/// server's setting. Omitted matters as much as the others: a column a server
/// added later fails the whole update on one that has not run it, so a field
/// the person did not touch is never sent.
abstract final class ChannelUpdatePatch {
  static Map<String, dynamic> of({
    String? name,
    int? retentionDays,
    bool clearRetentionDays = false,
    int? historyCap,
    bool clearHistoryCap = false,
    String? livekitNodeId,
    bool clearLivekitNodeId = false,
    bool? devicesFollowRetention,
    bool clearDevicesFollowRetention = false,
  }) => <String, dynamic>{
    'name': ?name,
    if (clearRetentionDays)
      'retention_days': null
    else
      'retention_days': ?retentionDays,
    if (clearHistoryCap) 'history_cap': null else 'history_cap': ?historyCap,
    // Null is a value here, not an omission: it is "automatic", which is
    // a different answer from "leave the pin alone".
    if (clearLivekitNodeId)
      'livekit_node_id': null
    else
      'livekit_node_id': ?livekitNodeId,
    if (clearDevicesFollowRetention)
      'devices_follow_retention': null
    else
      'devices_follow_retention': ?devicesFollowRetention,
  };
}
