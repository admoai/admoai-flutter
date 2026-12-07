// The pure checks of a scenario's `latencyPair` block (@admoai/sdk-scenarios 4.3.0,
// schemaVersion 9). No network and no SDK: the live runner feeds it the URLs the creative served
// and the first-party beacon URLs the SDK put on the wire, one list per response.
//
// What the manifest claims, per response: every recorded beacon ends with
// `sdk_decision_latency_ms=<n>&sdk_decision_request_id=<id>` appended after the served URL's own
// query (before any `#fragment`), each key exactly once. The recorded URLs equal, byte for byte
// and as a multiset, the served URLs of the beacons fired with that pair appended ([expectedSend]),
// so a lost or added character, or a touched signed token, fails. All beacons of one response
// carry the identical pair; two responses carry different ids.

const latencyKey = 'sdk_decision_latency_ms';
const requestIdKey = 'sdk_decision_request_id';

final _latencyValue = RegExp(r'^(0|[1-9][0-9]*)$');
final _requestIdValue = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
final _pairSuffix = RegExp('[?&]$latencyKey=([^&#]*)&$requestIdKey=([^&#]*)\$');
const _timingKeys = [latencyKey, requestIdKey, 'sdk_form_load_latency_ms'];

/// The keys `latencyPair` and its `expect` block may carry. Anything else fails the scenario.
const knownLatencyPairKeys = {'responses', 'fire', 'expect'};
const knownLatencyPairExpectKeys = {
  'everyBeaconCarriesPair',
  'samePairWithinResponse',
  'distinctIdAcrossResponses',
  'engineAcceptsEveryBeacon',
};
const knownLatencyPairFireItems = {'impression', 'click', 'custom'};

/// One message per problem with the SHAPE of a `latencyPair` block; empty means the runner can
/// execute it faithfully.
List<String> latencyPairShapeProblems(Object? block) {
  if (block is! Map) return ['latencyPair is an object (got $block)'];
  final problems = <String>[];
  final unknown = block.keys
      .where((k) => !knownLatencyPairKeys.contains(k))
      .toList()
    ..sort();
  if (unknown.isNotEmpty) {
    problems.add(
        'every latencyPair key is one this runner executes (unknown: $unknown)');
  }
  final responses = block['responses'];
  if (responses is! int || responses < 1) {
    problems
        .add('latencyPair.responses is a positive integer (got $responses)');
  }
  final fire = block['fire'];
  if (fire is! List ||
      fire.isEmpty ||
      fire.any((f) => !knownLatencyPairFireItems.contains(f))) {
    problems.add(
        'latencyPair.fire is a non-empty list of impression, click or custom (got $fire)');
  }
  final expect = block['expect'];
  if (expect is! Map) {
    problems.add('latencyPair.expect is an object (got $expect)');
  } else {
    final unknownExpect = expect.keys
        .where((k) => !knownLatencyPairExpectKeys.contains(k))
        .toList()
      ..sort();
    if (unknownExpect.isNotEmpty) {
      problems.add(
          'every latencyPair.expect key is one this runner executes (unknown: $unknownExpect)');
    }
    for (final entry in expect.entries) {
      if (entry.value is! bool) {
        problems.add(
            'latencyPair.expect.${entry.key} is a boolean (got ${entry.value})');
      }
    }
  }
  return problems;
}

/// [url] up to its first `#`; the fragment is kept apart.
String _beforeFragment(String url) {
  final i = url.indexOf('#');
  return i < 0 ? url : url.substring(0, i);
}

/// The (latency, id) a beacon carries, or null when the part of [url] before its first `#` does
/// not end with the pair.
({String latency, String id})? pairOf(String url) {
  final m = _pairSuffix.firstMatch(_beforeFragment(url));
  if (m == null) return null;
  return (latency: m.group(1)!, id: m.group(2)!);
}

bool _holdsTimingKey(String url) {
  final head = _beforeFragment(url);
  final q = head.indexOf('?');
  if (q < 0) return false;
  return head
      .substring(q + 1)
      .split('&')
      .any((p) => _timingKeys.contains(p.split('=').first));
}

/// The address the SDK should send for the served [served] URL: a test-side re-implementation of
/// the SDK rule (never the SDK's own appender). A URL that already holds a timing key is sent
/// unchanged; otherwise the pair goes after the query, before the fragment, with `?` when there
/// is no query, nothing when the query is empty or ends with `&`, else `&`.
String expectedSend(String served, String latency, String id) {
  if (_holdsTimingKey(served)) return served;
  final hash = served.indexOf('#');
  final head = hash < 0 ? served : served.substring(0, hash);
  final fragment = hash < 0 ? '' : served.substring(hash);
  final q = head.indexOf('?');
  final String separator;
  if (q < 0) {
    separator = '?';
  } else if (q == head.length - 1 || head.endsWith('&')) {
    separator = '';
  } else {
    separator = '&';
  }
  return '$head$separator$latencyKey=$latency&$requestIdKey=$id$fragment';
}

/// True when [recorded] is [served] with a pair the SDK can send appended, byte for byte; when [served]
/// already holds a timing key, true only for an identical [recorded].
bool isServedPlusPair(String recorded, String served) {
  if (_holdsTimingKey(served)) return recorded == served;
  final pair = pairOf(recorded);
  if (pair == null) return false;
  if (!_latencyValue.hasMatch(pair.latency) ||
      !_requestIdValue.hasMatch(pair.id)) {
    return false;
  }
  return recorded == expectedSend(served, pair.latency, pair.id);
}

int _occurrences(String url, String key) {
  final head = _beforeFragment(url);
  final queryStart = head.indexOf('?');
  if (queryStart < 0) return 0;
  return head
      .substring(queryStart + 1)
      .split('&')
      .where((p) => p.split('=').first == key)
      .length;
}

/// Failure messages for `everyBeaconCarriesPair`, `samePairWithinResponse` and
/// `distinctIdAcrossResponses`. [served] and [recorded] have one entry per response: the URLs the
/// creative served, and the first-party beacon URLs the SDK sent for it, in order. An empty result
/// means every claim holds. Pass false for a claim the scenario does not make.
List<String> latencyPairFailures({
  required List<List<String>> served,
  required List<List<String>> recorded,
  bool everyBeaconCarriesPair = true,
  bool samePairWithinResponse = true,
  bool distinctIdAcrossResponses = true,
}) {
  final failures = <String>[];
  if (served.length != recorded.length) {
    return [
      'one list of served URLs and one of recorded beacons per response '
          '(got ${served.length} and ${recorded.length})'
    ];
  }
  final idPerResponse = <String?>[];
  for (var r = 0; r < recorded.length; r++) {
    final where = 'response ${r + 1}';
    if (recorded[r].isEmpty) {
      failures.add('$where: at least one first-party beacon was sent');
    }
    final pairs = <({String latency, String id})>[];
    for (final url in recorded[r]) {
      final pair = pairOf(url);
      if (everyBeaconCarriesPair) {
        if (pair == null) {
          failures.add(
              '$where: the beacon ends with $latencyKey=<n>&$requestIdKey=<id> (got $url)');
        } else {
          if (!_latencyValue.hasMatch(pair.latency)) {
            failures.add(
                '$where: $latencyKey is a decimal integer >= 0 (got "${pair.latency}")');
          }
          if (!_requestIdValue.hasMatch(pair.id)) {
            failures.add(
                '$where: $requestIdKey is a lowercase hyphenated UUID v4 (got "${pair.id}")');
          }
        }
        for (final key in [latencyKey, requestIdKey]) {
          final n = _occurrences(url, key);
          if (n != 1) {
            failures.add('$where: $key appears exactly once (got $n in $url)');
          }
        }
      }
      if (pair != null) pairs.add(pair);
    }
    final problem = _beaconsVersusServed(
      served[r],
      recorded[r],
      pair: pairs.isEmpty ? null : pairs.first,
      requirePair: everyBeaconCarriesPair,
    );
    if (problem != null) failures.add('$where: $problem');
    if (samePairWithinResponse && pairs.length == recorded[r].length) {
      final distinct = pairs.map((p) => '${p.latency}/${p.id}').toSet();
      if (distinct.length > 1) {
        failures.add(
            '$where: every beacon carries the identical pair (got $distinct)');
      }
    }
    idPerResponse.add(pairs.isEmpty ? null : pairs.first.id);
  }
  if (distinctIdAcrossResponses) {
    final ids = idPerResponse.whereType<String>().toList();
    if (ids.length != idPerResponse.length ||
        ids.toSet().length != ids.length) {
      failures.add(
          'the request IDs of different responses differ (got $idPerResponse)');
    }
  }
  return failures;
}

/// A message when the recorded beacons are not, byte for byte and as a multiset, the served URLs
/// of the beacons fired with the response's pair appended; null when they are.
String? _beaconsVersusServed(
  List<String> served,
  List<String> recorded, {
  required ({String latency, String id})? pair,
  required bool requirePair,
}) {
  final String detail;
  if (requirePair) {
    final want = [
      for (final s in served)
        pair == null ? s : expectedSend(s, pair.latency, pair.id)
    ]..sort();
    final got = [...recorded]..sort();
    if (_sameList(want, got)) return null;
    detail = 'want $want, got $got';
  } else {
    final remaining = [...served];
    final unmatched = <String>[];
    for (final url in recorded) {
      final i =
          remaining.indexWhere((s) => url == s || isServedPlusPair(url, s));
      if (i < 0) {
        unmatched.add(url);
      } else {
        remaining.removeAt(i);
      }
    }
    if (unmatched.isEmpty && remaining.isEmpty) return null;
    detail = 'unmatched beacons $unmatched, served but not sent $remaining';
  }
  return 'the beacons are the served URLs of the beacons fired with the pair appended, '
      'byte for byte ($detail)';
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
