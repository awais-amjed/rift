/// Each server's clock, as this device can tell it.
///
/// A signed claim carries a time (`ClaimSignature`), and everybody who checks
/// it compares that time with their own idea of now. Devices disagree — a PC
/// that also boots Linux and keeps local time in its hardware clock is hours
/// out (a Windows VM twelve hours fast, Oct 4 2026) — so a claim is dated,
/// and judged, by the server's clock instead: each answer's `Date` header
/// ([APIResponse.serverTime]) says how far this device is from it.
///
/// One per session ([SessionRepository.clocks]), shared by everything that
/// signs or checks. A server that has not answered yet, or a browser that
/// cannot read the header, is on the device's clock.
class ServerClocks {
  ServerClocks({DateTime Function()? device})
    : _device = device ?? DateTime.now;

  final DateTime Function() _device;
  final Map<String, Duration> _offsets = {};

  /// [serverId] answered, by its clock, at [serverTime]. Null says nothing.
  void heard(String serverId, DateTime? serverTime) {
    if (serverTime == null) return;
    _offsets[serverId] = serverTime.difference(_device());
  }

  /// Now, by [serverId]'s clock.
  DateTime now(String serverId) =>
      _device().add(_offsets[serverId] ?? Duration.zero);

  /// [now] in milliseconds since the epoch, as claims carry it.
  int nowMs(String serverId) => now(serverId).millisecondsSinceEpoch;
}
