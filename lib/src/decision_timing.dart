/// SDK-internal: the network time of each decision answer, and the id the SDK
/// gives that answer, carried onto the first-party tracking events of that
/// answer. Internal: not exported, and never logged at any level.
library;

import 'dart:collection';
import 'dart:math';

import 'models/decision_response.dart';
import 'models/interactive_experience.dart';
import 'utils/boot_clock.dart';

/// How long one decision request took on the network, as the SDK measured it,
/// and the random id the SDK gave that answer. Created once per answer that
/// decoded and never changed afterwards: every first-party tracking event of
/// that answer carries the same pair.
final class DecisionTiming {
  /// Whole milliseconds from handing the request to the transport until the
  /// complete body was in memory, before it was read. Never negative.
  final int latencyMs;

  /// A lowercase, hyphenated UUID v4, created by the SDK for this answer only.
  final String requestId;

  const DecisionTiming(this.latencyMs, this.requestId);

  static const latencyParameter = 'sdk_decision_latency_ms';
  static const requestIdParameter = 'sdk_decision_request_id';
  static const formLoadParameter = 'sdk_form_load_latency_ms';

  static const _names = {
    latencyParameter,
    requestIdParameter,
    formLoadParameter
  };

  /// [url] with the pair (and the form load time, when given) appended after
  /// its own query, before any `#fragment`. The original characters are kept as
  /// they are, the token `e` included. A URL that already names any of these
  /// values, under its plain or percent-encoded name, is returned unchanged.
  String appendedTo(String url, {int? formLoadMs}) {
    final hash = url.indexOf('#');
    final beforeFragment = hash < 0 ? url : url.substring(0, hash);
    final fragment = hash < 0 ? '' : url.substring(hash);
    final queryStart = beforeFragment.indexOf('?');
    if (queryStart >= 0 &&
        _namesTimingValue(beforeFragment.substring(queryStart + 1))) {
      return url;
    }
    final added = StringBuffer('$latencyParameter=$latencyMs'
        '&$requestIdParameter=$requestId');
    if (formLoadMs != null) {
      added.write('&$formLoadParameter=${formLoadMs < 0 ? 0 : formLoadMs}');
    }
    final String separator;
    if (queryStart < 0) {
      separator = '?';
    } else if (beforeFragment.endsWith('?') || beforeFragment.endsWith('&')) {
      separator = '';
    } else {
      separator = '&';
    }
    return '$beforeFragment$separator$added$fragment';
  }

  static bool _namesTimingValue(String query) {
    for (final pair in query.split('&')) {
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      final rawName = eq < 0 ? pair : pair.substring(0, eq);
      if (_names.contains(rawName)) return true;
      try {
        if (_names.contains(Uri.decodeQueryComponent(rawName))) return true;
      } on ArgumentError {
        // Not valid percent-encoding: it cannot name one of ours.
      } on FormatException {
        // Likewise.
      }
    }
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is DecisionTiming &&
      other.latencyMs == latencyMs &&
      other.requestId == requestId;

  @override
  int get hashCode => Object.hash(latencyMs, requestId);

  /// Never prints the values, whoever prints the model that holds them.
  @override
  String toString() => 'DecisionTiming(<redacted>)';
}

/// Whole milliseconds between two monotonic readings in microseconds, rounded
/// down; zero when [endMicros] is not after [startMicros].
int wholeMilliseconds(int startMicros, int endMicros) =>
    endMicros > startMicros ? (endMicros - startMicros) ~/ 1000 : 0;

/// The pair for an answer whose request took [elapsed] on a monotonic clock.
DecisionTiming measuredDecisionTiming(Duration elapsed, {String? requestId}) =>
    DecisionTiming(wholeMilliseconds(0, elapsed.inMicroseconds),
        requestId ?? newRequestId());

final Random _secure = Random.secure();

/// A lowercase, hyphenated UUID v4 from the platform's secure random source.
String newRequestId() {
  final bytes = List<int>.generate(16, (_) => _secure.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

// ---- Carriers: the pair of an answer, on the objects decoded from it ----

final Expando<DecisionTiming> _timings = Expando<DecisionTiming>('timing');

/// The pair stamped on [carrier] (a [Tracking], [MatchedPointTracking],
/// [SlideTracking], [LeadGenerationExperience] or an `APIResponse`), or null.
/// Held beside the object rather than in it, so it is never part of the
/// object's identity, equality or public surface.
DecisionTiming? decisionTimingOf(Object? carrier) =>
    carrier == null ? null : _timings[carrier];

/// Stamps [timing] on every first-party tracking carrier of [decisions]: the
/// creatives' tracking, their matched points', slides' and lead form's.
void stampDecisionTiming(List<Decision> decisions, DecisionTiming timing) {
  for (final creative in _creativesOf(decisions)) {
    _timings[creative.tracking] = timing;
    for (final point in creative.matchedPoints) {
      final tracking = point.tracking;
      if (tracking != null) _timings[tracking] = timing;
    }
    for (final slide in creative.slides) {
      final tracking = slide.tracking;
      if (tracking != null) _timings[tracking] = timing;
    }
    final experience = creative.interactiveExperience;
    if (experience is LeadGenerationExperience) _timings[experience] = timing;
  }
}

/// Stamps [timing] on the API response object itself, so the SDK that asked for
/// it can find the pair without the public response type carrying it.
void stampDecisionTimingOnResponse(Object response, DecisionTiming timing) =>
    _timings[response] = timing;

/// Every first-party tracking URL [decisions] hold. Third-party trackers and
/// VAST addresses are never among them.
List<String> firstPartyTrackingUrls(List<Decision> decisions) {
  final urls = <String>[];
  void add(List<TrackingItem>? items) {
    if (items != null) urls.addAll(items.map((i) => i.url));
  }

  for (final creative in _creativesOf(decisions)) {
    final t = creative.tracking;
    for (final list in [
      t.impressions,
      t.clicks,
      t.custom,
      t.videoEvents,
      t.completions
    ]) {
      add(list);
    }
    for (final point in creative.matchedPoints) {
      add(point.tracking?.views);
      add(point.tracking?.taps);
      add(point.tracking?.clicks);
    }
    for (final slide in creative.slides) {
      add(slide.tracking?.views);
      add(slide.tracking?.clicks);
    }
  }
  return urls;
}

Iterable<Creative> _creativesOf(List<Decision> decisions) =>
    decisions.expand((d) => d.creatives ?? const <Creative>[]);

// ---- The registry behind fireTracking(url) ----

/// The SDK's in-memory memory of recent answers, so a URL the app fires by
/// itself through `AdMoai.fireTracking` can carry the pair of the one answer it
/// came from.
///
/// Bounded and expiring, never written to disk. A URL that two remembered
/// answers share, or that no remembered answer holds, has no pair: it is fired
/// unchanged.
class DecisionTimingRegistry {
  static const defaultCapacity = 1000;
  static const defaultMaxAgeMicros = 30 * 60 * 1000000;

  final int capacity;
  final int maxAgeMicros;
  final int Function() _nowMicros;

  /// Insertion order, oldest first. A null timing marks an ambiguous URL.
  final LinkedHashMap<String, ({DecisionTiming? timing, int atMicros})>
      _entries = LinkedHashMap();

  DecisionTimingRegistry({
    int capacity = defaultCapacity,
    this.maxAgeMicros = defaultMaxAgeMicros,
    int Function()? nowMicros,
  })  : capacity = capacity < 1 ? 1 : capacity,
        _nowMicros = nowMicros ?? _defaultClock();

  /// A clock that keeps counting while the device sleeps where it can be read,
  /// else a [Stopwatch]; decided once so readings share a time base.
  static int Function() _defaultClock() {
    if (bootClockNow() != null) {
      final sw = Stopwatch()..start();
      return () => bootClockNow()?.inMicroseconds ?? sw.elapsedMicroseconds;
    }
    final sw = Stopwatch()..start();
    return () => sw.elapsedMicroseconds;
  }

  /// Remembers every URL of one answer with that answer's pair.
  void remember(Iterable<String> urls, DecisionTiming timing) {
    final at = _nowMicros();
    for (final url in urls.toSet()) {
      final existing = _entries[url];
      if (existing != null && !_isExpired(existing.atMicros, at)) {
        if (existing.timing == timing) continue;
        _entries.remove(url);
        _entries[url] = (timing: null, atMicros: at);
        continue;
      }
      _entries.remove(url);
      _entries[url] = (timing: timing, atMicros: at);
    }
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// The pair of the one live answer that holds exactly [url], or null.
  DecisionTiming? timingFor(String url) {
    final found = _entries[url];
    if (found == null) return null;
    if (_isExpired(found.atMicros, _nowMicros())) {
      _entries.remove(url);
      return null;
    }
    return found.timing;
  }

  /// How many URLs are remembered, expired ones included until looked up.
  int get length => _entries.length;

  void clear() => _entries.clear();

  bool _isExpired(int atMicros, int nowMicros) =>
      nowMicros > atMicros && nowMicros - atMicros > maxAgeMicros;
}
