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
    } else if (queryStart == beforeFragment.length - 1 ||
        beforeFragment.endsWith('&')) {
      // An empty query (the first `?` is the last character) or a trailing
      // `&`. A later `?` inside the query is just a character of it.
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
///
/// Total: stamping is bookkeeping, so a part that cannot be walked (a malformed
/// matched point, say) is skipped and never turns a good answer into an error.
void stampDecisionTiming(List<Decision> decisions, DecisionTiming timing) {
  for (final creative in _safely(() => _creativesOf(decisions).toList()) ??
      const <Creative>[]) {
    _safely(() => _timings[creative.tracking] = timing);
    _safely(() => _stampMatchedPointMaps(creative, timing));
    _safely(() {
      for (final slide in creative.slides) {
        final tracking = slide.tracking;
        if (tracking != null) _timings[tracking] = timing;
      }
    });
    _safely(() {
      final experience = creative.interactiveExperience;
      if (experience is LeadGenerationExperience) _timings[experience] = timing;
    });
    _safely(() {
      final form = creative.formExperience;
      if (form != null) _timings[form] = timing;
    });
  }
}

/// Puts [timing] on the raw `tracking` map of every matched point in the
/// creative's `contents`, one point at a time. `matchedPoints` parses those
/// maps afresh on each read, and each parsed tracking copies the pair from its
/// map ([copyDecisionTiming]), so no parsed object is cached anywhere.
void _stampMatchedPointMaps(Creative creative, DecisionTiming timing) {
  for (final content in creative.contents) {
    if (content.key != matchedPointsContentKey) continue;
    final raw = content.value;
    if (raw is! List) return;
    for (final point in raw) {
      _safely(() {
        if (point is Map && point['tracking'] is Map) {
          _timings[point['tracking'] as Object] = timing;
        }
      });
    }
    return;
  }
}

/// Copies the pair stamped on [from] (a raw JSON map) onto [to], when there is
/// one. Called where a tracking object is parsed from its map.
void copyDecisionTiming(Object from, Object to) {
  final timing = _timings[from];
  if (timing != null) _timings[to] = timing;
}

T? _safely<T>(T Function() body) {
  try {
    return body();
  } catch (_) {
    return null;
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
    // One raw point at a time, each in its own try: a point that cannot be
    // parsed (a distance of 1e401, say) skips only itself.
    for (final content in creative.contents) {
      if (content.key != matchedPointsContentKey) continue;
      final raw = content.value;
      if (raw is! List) break;
      for (final entry in raw) {
        _safely(() {
          final point = MatchedPoint.tryFromJson(entry);
          add(point?.tracking?.views);
          add(point?.tracking?.taps);
          add(point?.tracking?.clicks);
        });
      }
      break;
    }
    _safely(() {
      for (final slide in creative.slides) {
        add(slide.tracking?.views);
        add(slide.tracking?.clicks);
      }
    });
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

  /// Distinct associations kept per URL: two are enough to say "more than one".
  static const _perUrl = 2;

  final int capacity;
  final int maxAgeMicros;

  /// Null when the clock chosen at creation can no longer be read.
  final int? Function() _nowMicros;

  /// Insertion order, oldest URL first. Each URL keeps its newest distinct
  /// pairs, each with the time it was last remembered, so each answer's
  /// association expires on its own.
  final LinkedHashMap<String, List<({DecisionTiming timing, int atMicros})>>
      _entries = LinkedHashMap();

  /// [nowMicros] replaces the clock entirely. Otherwise the clock is chosen
  /// here, once: [bootClock] (the device's sleep-counting clock) if it answers
  /// now, else a [Stopwatch] started now. The two are never mixed: if the chosen
  /// boot clock later fails, the registry remembers nothing new and finds
  /// nothing.
  DecisionTimingRegistry({
    int capacity = defaultCapacity,
    this.maxAgeMicros = defaultMaxAgeMicros,
    int? Function()? nowMicros,
    Duration? Function()? bootClock,
  })  : capacity = capacity < 1 ? 1 : capacity,
        _nowMicros = nowMicros ?? _chooseClock(bootClock ?? bootClockNow);

  static int? Function() _chooseClock(Duration? Function() boot) {
    if (boot() != null) return () => boot()?.inMicroseconds;
    final sw = Stopwatch()..start();
    return () => sw.elapsedMicroseconds;
  }

  /// Remembers every URL of one answer with that answer's pair.
  void remember(Iterable<String> urls, DecisionTiming timing) {
    final at = _nowMicros();
    if (at == null) return;
    for (final url in urls.toSet()) {
      final live = (_entries.remove(url) ?? const [])
          .where((e) => !_isExpired(e.atMicros, at) && e.timing != timing)
          .toList()
        ..add((timing: timing, atMicros: at));
      _entries[url] =
          live.length > _perUrl ? live.sublist(live.length - _perUrl) : live;
    }
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// The pair of the one live answer that holds exactly [url], or null: none
  /// when no live answer holds it, none when more than one distinct pair does.
  DecisionTiming? timingFor(String url) {
    final found = _entries[url];
    if (found == null) return null;
    final now = _nowMicros();
    if (now == null) return null;
    final live = found.where((e) => !_isExpired(e.atMicros, now)).toList();
    if (live.isEmpty) {
      _entries.remove(url);
      return null;
    }
    if (live.length != found.length) _entries[url] = live;
    return live.length == 1 ? live.single.timing : null;
  }

  /// How many URLs are remembered, expired ones included until looked up.
  int get length => _entries.length;

  void clear() => _entries.clear();

  bool _isExpired(int atMicros, int nowMicros) =>
      nowMicros > atMicros && nowMicros - atMicros > maxAgeMicros;
}
