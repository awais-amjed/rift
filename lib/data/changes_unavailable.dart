/// A catch-up read that failed: the server was out of reach or refused. The
/// catch-up stops and asks again from the same time next run.
class ChangesUnavailable implements Exception {
  final String? reason;
  const ChangesUnavailable(this.reason);

  @override
  String toString() => 'ChangesUnavailable($reason)';
}
