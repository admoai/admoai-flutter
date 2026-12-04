// The pure checks of a scenario's `latencyPair` block (@admoai/sdk-scenarios 4.3.0,
// schemaVersion 9). No network and no SDK: the live runner feeds it the URLs the creative served
// and the first-party beacon URLs the SDK put on the wire, one list per response.
//
// What the manifest claims, per response: every recorded beacon ends with
// `sdk_decision_latency_ms=<n>&sdk_decision_request_id=<id>` appended after the served URL's own
// query, each key exactly once, and taking the two keys off gives back a served URL byte for
// byte (so the signed token is untouched). All beacons of one response carry the identical
// pair; two responses carry different ids.

const latencyKey = 'sdk_decision_latency_ms';
const requestIdKey = 'sdk_decision_request_id';

final _latencyValue = RegExp(r'^(0|[1-9][0-9]*)$');
final _requestIdValue = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
final _pairSuffix = RegExp('[?&]$latencyKey=([^&#]*)&$requestIdKey=([^&#]*)\$');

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
  }
  return problems;
}

/// The (latency, id) a beacon carries, or null when [url] does not end with the pair.
({String latency, String id})? pairOf(String url) {
  final m = _pairSuffix.firstMatch(url);
  if (m == null) return null;
  return (latency: m.group(1)!, id: m.group(2)!);
}

int _occurrences(String url, String key) {
  final queryStart = url.indexOf('?');
  if (queryStart < 0) return 0;
  final fragmentStart = url.indexOf('#', queryStart);
  final end = fragmentStart < 0 ? url.length : fragmentStart;
  return url
      .substring(queryStart + 1, end)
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
        if (pair != null) {
          final withoutPair = url.substring(0, url.length - _pairLength(url));
          // The served URL had no query when the SDK had to open one with `?`.
          final separator = url[url.length - _pairLength(url)];
          final opensQuery = !withoutPair.contains('?');
          if (separator != (opensQuery ? '?' : '&') ||
              !served[r].contains(withoutPair)) {
            failures.add(
                '$where: removing the pair gives back a URL the creative served '
                '(got $withoutPair)');
          }
        }
      }
      if (pair != null) pairs.add(pair);
    }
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

int _pairLength(String url) {
  final m = _pairSuffix.firstMatch(url)!;
  return url.length - m.start;
}
