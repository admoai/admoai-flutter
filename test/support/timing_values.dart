/// The values the SDK adds to its own first-party tracking events (sdk_decision_latency_ms,
/// sdk_decision_request_id, sdk_form_load_latency_ms). The served address is what the scenario
/// names, and the values differ on every run.
const timingValueNames = {
  'sdk_decision_latency_ms',
  'sdk_decision_request_id',
  'sdk_form_load_latency_ms',
};

/// `url` without the timing values, for IDENTIFYING which served beacon a recorded URL is (a label
/// or a lookup key). Empty query segments go too, so it hides lost or added `&`: never use it to
/// assert "the same URL"; that is `isServedPlusPair` in latency_pair.dart.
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
