/// The values the SDK adds to its own first-party tracking events (sdk_decision_latency_ms,
/// sdk_decision_request_id, sdk_form_load_latency_ms). Scenario runners compare a beacon on the
/// address without them: the served address is what the scenario names, and the values differ
/// on every run.
const timingValueNames = {
  'sdk_decision_latency_ms',
  'sdk_decision_request_id',
  'sdk_form_load_latency_ms',
};

/// `url` without the timing values, every other character kept as it was sent. Empty query
/// segments go too, so a served `?e=abc&` and the `?e=abc&<pair>` the SDK sent for it both
/// read `?e=abc`: compare `withoutTimingValues(recorded)` with `withoutTimingValues(served)`.
String withoutTimingValues(String url) {
  final queryStart = url.indexOf('?');
  if (queryStart < 0) return url;
  final fragmentStart = url.indexOf('#', queryStart);
  final end = fragmentStart < 0 ? url.length : fragmentStart;
  final kept = url
      .substring(queryStart + 1, end)
      .split('&')
      .where((pair) =>
          pair.isNotEmpty && !timingValueNames.contains(pair.split('=').first))
      .join('&');
  final base = url.substring(0, queryStart);
  final fragment = url.substring(end);
  return kept.isEmpty ? '$base$fragment' : '$base?$kept$fragment';
}
