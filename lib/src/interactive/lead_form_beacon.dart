/// SDK-internal: delivery of the form's own tracking beacons (form open, form
/// start, website click), with the attempts the iOS and Android SDKs use.
/// Internal: not exported.
library;

/// The wait before each attempt: at once, then one second, then two.
const List<Duration> formEventBeaconSchedule = [
  Duration.zero,
  Duration(seconds: 1),
  Duration(seconds: 2),
];

/// Sends one beacon through [send] (which answers the HTTP status or throws) at
/// most three times. Any status below 500, redirects included, is delivered and
/// ends it; a 4xx is final and never retried. A network error or a 5xx is tried
/// again after the next wait. When the last attempt fails, [onGiveUp] runs once.
/// Never throws.
Future<void> deliverFormEventBeacon(
  Future<int> Function() send, {
  required void Function() onGiveUp,
  Future<void> Function(Duration) wait = _wait,
}) async {
  for (final delay in formEventBeaconSchedule) {
    if (delay > Duration.zero) await wait(delay);
    try {
      if (await send() < 500) return;
    } catch (_) {
      // A transport error: try again.
    }
  }
  onGiveUp();
}

Future<void> _wait(Duration d) => Future<void>.delayed(d);
