import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/models/form_experience.dart'
    show formExperienceLaunch;
import 'package:admoai/src/models/interactive_experience.dart'
    show leadGenerationLaunch;

import '../support/creative_expectations.dart';
import '../support/latency_pair.dart';
import '../support/timing_values.dart';
import 'journey_e2e_harness.dart';

/// Shared cross-SDK manifest interpreter.
///
/// Executes `scenarios.json`, the cross-SDK scenario manifest. The manifest is the single
/// definition of each declarative scenario; this file is only the Dart interpreter for it.
///
/// Why a manifest: the 37 hand-written journey scenarios exist three times, once per language,
/// and they had ALREADY drifted — Android's K1 asserted less than iOS's and Flutter's, which is
/// why a pinned-ULID bug failed on only two of three suites. Every hand-written scenario is three
/// more chances to diverge. Here a scenario is added once, as data, and all three SDKs execute the
/// same claims.
///
/// Scope: declarative scenarios only. Anything procedural (log capture, concurrency, retry, TTL
/// sleeps) stays hand-written, because that genuinely differs per platform.

/// The manifest `schemaVersion`s this runner executes. 7 is 6 plus `request.interactiveExperience`
/// (@admoai/sdk-scenarios 4.0.0); 8 adds `expect.creative.interactiveExperience` (4.1.0); 9 adds
/// `latencyPair` on a live scenario (4.3.0); 10 adds `request.interactiveExperience.supportedTypes`
/// (4.6.0); 11 lets `expect.creative.interactiveExperience` omit `prefillAttributeKeys` (the
/// descriptor then carries none); 12 adds the `slideChange` step of `slideTracking`; 13 adds
/// the declared type `save_to_wallet`; 14 adds `request.acceptLanguage` and
/// `expect.creative.metadata.language`.
const supportedSchemaVersions = {6, 7, 8, 9, 10, 11, 12, 13, 14};

/// Throws a [StateError] naming the fix when [schemaVersion] is not one this runner executes.
void requireSupportedSchemaVersion(Object? schemaVersion) {
  if (supportedSchemaVersions.contains(schemaVersion)) return;
  throw StateError(
    'scenarios.json is schemaVersion $schemaVersion; this runner knows schemaVersion '
    '${(supportedSchemaVersions.toList()..sort()).join(' and ')} (the live expect.creative keys metadata, templateKey, contentKeys, '
    'styleIn, journeyStageKey, slides and clickKeys, and slideTracking on a live scenario; request.device and a request.custom[].value that is a list of strings; '
    'and, from schemaVersion 7, request.interactiveExperience sent through the Lead Generation opt-in, from schemaVersion 8 expect.creative.interactiveExperience, and from schemaVersion 9 latencyPair, from schemaVersion 10 request.interactiveExperience.supportedTypes sent through the per-type declarations, from schemaVersion 11 expect.creative.interactiveExperience without prefillAttributeKeys, from schemaVersion 12 the slideChange step of slideTracking, from schemaVersion 13 the declared type save_to_wallet, and from schemaVersion 14 request.acceptLanguage and expect.creative.metadata.language); fixtureScenarios and their slideTracking run as unit tests in '
    'test/fixture_scenarios_test.dart',
  );
}

Map<String, dynamic> loadManifest() {
  // Resolved relative to the test file so it works under `flutter test` from any cwd.
  final file = File('test/e2e/scenarios.json');
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void manifestGroup(E2eReport report) {
  final manifest = loadManifest();
  // The live runner executes `scenarios` only. Version 2 added `fixtureScenarios` (offline,
  // golden decision-wire files): they run as unit tests, and a runner that read a newer
  // manifest as if it were version 1 would silently skip half of it.
  requireSupportedSchemaVersion(manifest['schemaVersion']);
  final scenarios =
      (manifest['scenarios'] as List).cast<Map<String, dynamic>>();

  for (final entry in scenarios) {
    scenario(
      report,
      entry['id'] as String,
      entry['title'] as String,
      (notes) => _run(entry, notes),
    );
  }
}

Future<void> _run(Map<String, dynamic> entry, List<String> notes) async {
  final request = entry['request'] as Map<String, dynamic>;
  final expect = entry['expect'] as Map<String, dynamic>;
  final unknownKeys =
      entry.keys.where((k) => !knownScenarioKeys.contains(k)).toList();
  check(unknownKeys.isEmpty,
      'every scenario key is one this runner executes (unknown: $unknownKeys)');
  final shapeProblems = validateScenarioShape(entry);
  check(shapeProblems.isEmpty, shapeProblems.join('; '));

  // 'none' means: no apiVersion at all, so no version header is sent.
  final rawVersion = request['apiVersion'] as String?;
  // A request that opts into Lead Generation reaches the engine by a non-loopback host, so the
  // engine mints an https launchUrl (it keeps http only for loopback and SDKs refuse that).
  String? baseUrl;
  if (request.containsKey('interactiveExperience')) {
    baseUrl = await leadGenE2eBaseUrl();
    notes.add(
        'engine reached at $baseUrl (non-loopback, for an https launchUrl)');
    if ((request['interactiveExperience'] as Map?)?['supported'] == false) {
      notes.add('supported: false: the app never opts in, so the request '
          'carries no Lead Generation support');
    }
  }
  // The language is the SDK's own defaultLanguage, so it goes out as
  // Accept-Language through the SDK, never as a header the runner adds.
  final language = scenarioLanguage(entry['id'] as String? ?? '?', request);
  final driver = await (rawVersion == null
      ? newDriver(baseUrl: baseUrl, defaultLanguage: language)
      : newDriver(
          apiVersion: rawVersion == 'none' ? null : rawVersion,
          baseUrl: baseUrl,
          defaultLanguage: language));

  try {
    applyScenarioDevice(driver.sdk, request['device']);
    applyScenarioInteractiveExperience(
        driver.sdk, request['interactiveExperience']);
    final builder = driver.sdk.createRequestBuilder();
    for (final p
        in (request['placements'] as List).cast<Map<String, dynamic>>()) {
      builder.addPlacement(
        key: p['key'] as String,
        count: p['count'] as int?,
        format: _format(p['format'] as String?),
        advertiserId: p['advertiserId'] as String?,
        templateId: p['templateId'] as String?,
      );
    }
    for (final c
        in ((request['custom'] as List?) ?? []).cast<Map<String, dynamic>>()) {
      builder.addCustomTargeting(key: c['key'] as String, value: c['value']);
    }
    if (request['session'] != null) {
      builder.setSessionId(freshSession((entry['id'] as String).toLowerCase()));
    }
    if (request['journeyOpt'] != null) {
      builder.setJourneyOpt(
          request['journeyOpt'] == 'in' ? JourneyOpt.optIn : JourneyOpt.optOut);
    }
    // Sponsored Pin: a radius or a bounds search. Declarative so the same manifest entry
    // drives all three SDKs, each through its own idiom for the two shapes.
    final distance = request['distance'] as Map<String, dynamic>?;
    if (distance != null) {
      final lat = (distance['latitude'] as num).toDouble();
      final lng = (distance['longitude'] as num).toDouble();
      final limit = distance['limit'] as int?;
      final bounds = distance['bounds'] as Map<String, dynamic>?;
      builder.setDistanceTargeting(
        bounds == null
            ? Distance.radius(
                latitude: lat,
                longitude: lng,
                radiusMeters: (distance['radius'] as num).toDouble(),
                limit: limit,
              )
            : Distance.bounds(
                latitude: lat,
                longitude: lng,
                bounds: DistanceBounds(
                  north: (bounds['north'] as num).toDouble(),
                  south: (bounds['south'] as num).toDouble(),
                  east: (bounds['east'] as num).toDouble(),
                  west: (bounds['west'] as num).toDouble(),
                ),
                limit: limit,
              ),
      );
    }

    final outcome = expect['outcome'] as String;

    // --- error outcomes ---------------------------------------------------------------
    if (outcome == 'error') {
      final expectedError = expect['error'] as Map<String, dynamic>;
      final kind = expectedError['kind'] as String;
      try {
        final built = builder.build();
        await driver.sdk.requestAds(built);
        check(false, 'the request is rejected (it succeeded instead)');
      } on ArgumentError catch (e) {
        check(kind == 'local',
            'a local SDK error is expected for this scenario (got $e)');
        notes.add('rejected locally as ArgumentError, no network call');
        return;
      } on ValidationError catch (e) {
        check(kind != 'local', 'the SDK rejects this before any network call');
        final code = expectedError['code'] as int?;
        if (code != null) {
          check(e.errors.any((err) => err.code == code),
              'the engine error code is $code (got ${e.errors.map((x) => x.code).toList()})');
        }
        notes.add(
            'rejected with ${e.errors.map((x) => '[${x.code}] ${x.message}').join()}');
        return;
      }
      return;
    }

    // --- served / no-ad ---------------------------------------------------------------
    final built = builder.build();
    final APIResponse<List<Decision>> response;
    try {
      response = await driver.sdk.requestAds(built);
    } catch (e) {
      if (baseUrl == null) rethrow;
      throw StateError(
          'the engine could not be reached at $baseUrl, the non-loopback host the Lead '
          'Generation scenarios use ($e). Check that the engine port is published on every '
          'interface, or set $leadGenBaseUrlEnv to an address of this machine that reaches it.');
    }
    final responseReceivedAt = DateTime.now();
    final decisions = response.body.data ?? <Decision>[];

    final expectedDecisions = expect['decisions'] as int?;
    if (expectedDecisions != null) {
      check(decisions.length == expectedDecisions,
          'the response carries $expectedDecisions decision(s) (got ${decisions.length})');
    }
    if (expect['decisionsMatchRequest'] == true) {
      final requested = (request['placements'] as List)
          .cast<Map<String, dynamic>>()
          .map((p) => p['key'] as String)
          .toSet();
      final returned = decisions.map((d) => d.placement).toSet();
      check(
          requested.difference(returned).isEmpty &&
              returned.difference(requested).isEmpty,
          'every requested placement is keyed back: $requested vs $returned');
    }

    check(decisions.isNotEmpty, 'at least one decision is returned');
    final decision = decisions.first;
    final creatives = decision.creatives ?? <Creative>[];

    if (outcome == 'noAd') {
      check(decision.isNoAd,
          'the decision is a clean no-ad (got ${creatives.length} creatives)');
      check(!decision.hasCreative, 'hasCreative is false');
      notes.add('no-ad on ${decision.placement}, nothing exposed to fire');
      return;
    }

    check(
        decision.hasCreative, 'a creative is served on ${decision.placement}');

    final atMost = expect['creativesAtMost'] as int?;
    if (atMost != null) {
      check(creatives.length <= atMost,
          'at most $atMost creatives are returned (got ${creatives.length})');
      notes.add('returned ${creatives.length} creative(s)');
    }
    if (expect['creativesDistinct'] == true && creatives.length > 1) {
      final ids = creatives
          .map((c) => c.metadata?.creativeId)
          .whereType<String>()
          .toList();
      check(ids.toSet().length == ids.length,
          'the returned creatives are distinct (got $ids)');
    }

    final creativeExpect = expect['creative'] as Map<String, dynamic>?;
    if (creativeExpect != null) {
      _assertCreative(creatives.first, creativeExpect, notes,
          responseReceivedAt: responseReceivedAt);
    }
    final slideTracking = entry['slideTracking'] as Map<String, dynamic>?;
    if (slideTracking != null) {
      check(creativeExpect?.containsKey('slides') == true,
          'slideTracking requires expect.creative.slides');
      await runSlideTracking(
          slideTracking, driver.sdk, driver.client, creatives.first, notes);
    }
    final latencyPair = entry['latencyPair'] as Map<String, dynamic>?;
    if (latencyPair != null) {
      check(outcome == 'served', 'latencyPair requires outcome served');
      await _runLatencyPair(latencyPair, driver, built, creatives.first, notes);
    }
    final pinTracking = entry['pinTracking'] as Map<String, dynamic>?;
    if (pinTracking != null) {
      await _runPinTracking(
          pinTracking, driver, creatives.first.matchedPoints, notes,
          fetchAgain: () async {
        final again = await driver.sdk.requestAds(built);
        return again.body.data?.firstOrNull?.creatives?.firstOrNull
                ?.matchedPoints ??
            const <MatchedPoint>[];
      });
    }
  } finally {
    driver.sdk.disableInteractiveExperiences();
    driver.sdk.disablePreferenceCollector();
    driver.sdk.disableSaveToWallet();
    AdMoai.secureSurfaceAvailableForTesting = null;
    driver.dispose();
  }
}

// ---- Sponsored Pin tracking (adhub#4410) ----
//
// `pinTracking` replays what a map does with the pins it was served, through the SDK's real
// point-tracking calls, and asserts what actually reached the engine. The semantics are the
// manifest's, so all three interpreters implement them identically:
//
// - Steps run in order against the pins of the CURRENT response — the first creative of the
//   first decision. `{"newResponse": true}` sends the scenario's request again and makes its pins
//   current.
// - `{"views": "all"}` → `trackPointViews(all)`; `{"views": {"from": a, "to": b}}` →
//   `trackPointViews(pins.sublist(a, b))`; `{"view": i}` → `trackPointView(pins[i])`;
//   `{"tap": i}` and `{"click": i}` → `trackPointTap` / `trackPointClick` on `pins[i]`.
// - Expected beacons are derived from the steps: every view URL of every pin a view step named,
//   once; every tap/click URL, once per call naming it. The runner waits for that many tracking
//   GETs, then a further 1.5 s so a duplicate arriving late is still caught.
// - `viewsOncePerResponse`: each expected view URL was sent exactly once, and no view URL of a
//   pin the app never showed was sent. `interactionsEveryCall`: each tap/click URL was sent once
//   per call. `newResponseHasNewViewUrls`: no view URL repeats across responses.
//   `engineAcceptsEveryBeacon`: the engine answered every tracking GET with a status below 400.
//   Always: the total number of tracking GETs equals the expected total — nothing stray.

// The served address, without any timing value, to IDENTIFY a beacon: a recorded one is stripped
// the same way, so the two meet. That the recorded URL is the served one plus the pair, byte for
// byte, is judged separately by `isServedPlusPair`.
Iterable<String> _viewUrls(MatchedPoint p) =>
    (p.tracking?.views ?? const []).map((t) => withoutTimingValues(t.url));

Future<void> _runPinTracking(
  Map<String, dynamic> pinTracking,
  Driver driver,
  List<MatchedPoint> served,
  List<String> notes, {
  required Future<List<MatchedPoint>> Function() fetchAgain,
}) async {
  final sdk = driver.sdk;
  final client = driver.client;
  final responses = <List<MatchedPoint>>[served];
  final expectedViews = <String>{};
  final expectedInteractions = <String, int>{};

  MatchedPoint pick(int i) {
    final pins = responses.last;
    check(i < pins.length,
        'the response carries a pin at index $i (got ${pins.length})');
    return pins[i];
  }

  // Compared on the served address: the SDK adds its timing values to a first-party beacon and
  // they differ on every run.
  List<String> tracking() => client.sent
      .where((u) => u.contains('/v1/tracking'))
      .map(withoutTimingValues)
      .toList();

  // The decision that served this scenario went through the recorder too; only beacons count.
  client.sent.clear();
  client.answered.clear();
  for (final step
      in (pinTracking['steps'] as List).cast<Map<String, dynamic>>()) {
    if (step['newResponse'] == true) {
      final pins = await fetchAgain();
      check(pins.isNotEmpty, 'the new decision response carries pins');
      responses.add(pins);
    }
    final views = step['views'];
    if (views != null) {
      final pins = responses.last;
      final List<MatchedPoint> slice;
      if (views is String) {
        check(views == 'all', 'views is "all" or {from, to}');
        slice = pins;
      } else {
        final range = views as Map<String, dynamic>;
        final from = range['from'] as int;
        final to = range['to'] as int;
        check(to <= pins.length,
            'the response carries $to pins (got ${pins.length})');
        slice = pins.sublist(from, to);
      }
      sdk.trackPointViews(slice);
      for (final p in slice) {
        expectedViews.addAll(_viewUrls(p));
      }
    }
    final view = step['view'] as int?;
    if (view != null) {
      final p = pick(view);
      sdk.trackPointView(p);
      expectedViews.addAll(_viewUrls(p));
    }
    final tap = step['tap'] as int?;
    if (tap != null) {
      final p = pick(tap);
      sdk.trackPointTap(p);
      for (final t in p.tracking?.taps ?? const <TrackingItem>[]) {
        expectedInteractions.update(withoutTimingValues(t.url), (n) => n + 1,
            ifAbsent: () => 1);
      }
    }
    final click = step['click'] as int?;
    if (click != null) {
      final p = pick(click);
      sdk.trackPointClick(p);
      for (final t in p.tracking?.clicks ?? const <TrackingItem>[]) {
        expectedInteractions.update(withoutTimingValues(t.url), (n) => n + 1,
            ifAbsent: () => 1);
      }
    }
  }

  final interactionTotal = expectedInteractions.values.fold(0, (a, b) => a + b);
  final expectedTotal = expectedViews.length + interactionTotal;
  check(expectedTotal > 0, 'the steps name at least one beacon to send');
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (
      tracking().length < expectedTotal && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  final sent = tracking();
  // Every served first-party tracker of every response, by identity, to judge each sent URL.
  final servedByIdentity = <String, Set<String>>{};
  for (final p in responses.expand((pins) => pins)) {
    final t = p.tracking;
    for (final item in [
      ...?t?.views,
      ...?t?.taps,
      ...?t?.clicks,
    ]) {
      servedByIdentity
          .putIfAbsent(withoutTimingValues(item.url), () => {})
          .add(item.url);
    }
  }
  for (final raw in client.sent.where((u) => u.contains('/v1/tracking'))) {
    final candidates = servedByIdentity[withoutTimingValues(raw)] ?? const {};
    check(candidates.any((s) => isServedPlusPair(raw, s)),
        'a sent beacon is a served URL plus the timing pair, byte for byte (got $raw)');
  }
  final counts = <String, int>{};
  for (final u in sent) {
    counts.update(u, (n) => n + 1, ifAbsent: () => 1);
  }
  final e = pinTracking['expect'] as Map<String, dynamic>;

  if (e['viewsOncePerResponse'] == true) {
    final everyViewUrl =
        responses.expand((pins) => pins).expand(_viewUrls).toSet();
    for (final url in expectedViews) {
      check(counts[url] == 1,
          "a shown pin's view beacon is sent exactly once (got ${counts[url] ?? 0})");
    }
    final unexpected =
        sent.toSet().intersection(everyViewUrl).difference(expectedViews);
    check(unexpected.isEmpty,
        'no view beacon is sent for a pin the app never showed (got ${unexpected.length})');
  }
  if (e['interactionsEveryCall'] == true) {
    expectedInteractions.forEach((url, times) {
      check(counts[url] == times,
          'a tap/click beacon is sent on every call: $times (got ${counts[url] ?? 0})');
    });
  }
  check(sent.length == expectedTotal,
      'exactly $expectedTotal tracking GETs reach the engine, nothing stray (got ${sent.length})');
  if (e['newResponseHasNewViewUrls'] == true) {
    check(responses.length >= 2, 'the steps fetched a second response');
    final perResponse =
        responses.map((pins) => pins.expand(_viewUrls).toSet()).toList();
    for (var i = 0; i < perResponse.length; i++) {
      for (var j = i + 1; j < perResponse.length; j++) {
        check(perResponse[i].intersection(perResponse[j]).isEmpty,
            'a new response mints new view URLs for the same pins');
      }
    }
  }
  if (e['engineAcceptsEveryBeacon'] == true) {
    List<(String, int)> answers() =>
        client.answered.where((a) => a.$1.contains('/v1/tracking')).toList();
    final answerDeadline = DateTime.now().add(const Duration(seconds: 10));
    while (answers().length < sent.length &&
        DateTime.now().isBefore(answerDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final all = answers();
    check(all.length == sent.length,
        'the engine answered every beacon (${all.length}/${sent.length})');
    final rejected =
        all.where((a) => a.$2 < 200 || a.$2 >= 400).map((a) => a.$2).toList();
    check(rejected.isEmpty,
        'the engine accepts every beacon (rejected: $rejected)');
  }
  notes.add(
      '${responses.length} response(s), ${responses.map((p) => p.length).toList()} pins: '
      '${expectedViews.length} view GET(s), $interactionTotal tap/click GET(s), '
      '${sent.length} sent in total');
}

// ---- Decision latency pair (schemaVersion 9) ----
//
// `latencyPair` asks the SDK for the scenario's request `responses` times, one after the other,
// and for each response fires the listed beacons on its first creative through the SDK's own
// helpers (`impression` -> fireImpression "default"; `click` -> fireClick "default", else the
// first click key; `custom` -> fireCustomEvent with the first custom key). What reached the
// engine is judged by the pure checks in test/support/latency_pair.dart.

Future<void> _runLatencyPair(
  Map<String, dynamic> block,
  Driver driver,
  DecisionRequest built,
  Creative first,
  List<String> notes,
) async {
  final sdk = driver.sdk;
  final client = driver.client;
  final responses = block['responses'] as int;
  final fire = (block['fire'] as List).cast<String>();
  final e = block['expect'] as Map<String, dynamic>;

  List<String> tracking() =>
      client.sent.where((u) => u.contains('/v1/tracking')).toList();

  final served = <List<String>>[];
  final recorded = <List<String>>[];
  for (var r = 0; r < responses; r++) {
    // The first response is the one that already served the scenario's creative checks.
    final creative = r == 0
        ? first
        : (await sdk.requestAds(built))
            .body
            .data
            ?.firstOrNull
            ?.creatives
            ?.firstOrNull;
    check(creative != null, 'response ${r + 1} serves a creative');
    final t = creative!.tracking;
    // The decisions went through the recorder too; only the beacons of this response count.
    client.sent.clear();
    client.answered.clear();
    final servedForFired = <String>[];
    for (final item in fire) {
      switch (item) {
        case 'impression':
          sdk.fireImpression(t, key: 'default');
          servedForFired.add(_servedUrl(t.impressions, 'default'));
        case 'click':
          final keys = (t.clicks ?? const <TrackingItem>[]).map((c) => c.key);
          check(keys.isNotEmpty, 'the creative serves a click beacon');
          final key = keys.contains('default') ? 'default' : keys.first;
          sdk.fireClick(t, key: key);
          servedForFired.add(_servedUrl(t.clicks, key));
        case 'custom':
          final keys = (t.custom ?? const <TrackingItem>[]).map((c) => c.key);
          check(keys.isNotEmpty, 'the creative serves a custom beacon');
          sdk.fireCustomEvent(t, keys.first);
          servedForFired.add(_servedUrl(t.custom, keys.first));
      }
    }
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (
        tracking().length < fire.length && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // So a stray or duplicate beacon arriving late is still caught.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    recorded.add(tracking());
    check(recorded.last.length == fire.length,
        'response ${r + 1}: exactly ${fire.length} first-party beacon(s) are sent (got ${recorded.last.length})');
    served.add(servedForFired);
    if (e['engineAcceptsEveryBeacon'] == true) {
      await _checkEngineAccepts(client, recorded.last.length);
    }
  }

  final failures = latencyPairFailures(
    served: served,
    recorded: recorded,
    everyBeaconCarriesPair: e['everyBeaconCarriesPair'] == true,
    samePairWithinResponse: e['samePairWithinResponse'] == true,
    distinctIdAcrossResponses: e['distinctIdAcrossResponses'] == true,
  );
  check(failures.isEmpty, failures.join('; '));
  notes.add('$responses response(s), '
      '${recorded.map((r) => r.length).toList()} beacon(s) each, ids '
      '${recorded.map((r) => pairOf(r.first)?.id).toList()}');
}

/// The URL the creative served for [key] in [items].
String _servedUrl(List<TrackingItem>? items, String key) {
  final match = (items ?? const <TrackingItem>[]).where((i) => i.key == key);
  check(match.isNotEmpty, 'the creative serves a beacon "$key"');
  return match.first.url;
}

/// `engineAcceptsEveryBeacon`: the engine answered every tracking GET of the response, and none
/// with a status of 400 or more.
Future<void> _checkEngineAccepts(RecordingClient client, int sent) async {
  List<(String, int)> answers() =>
      client.answered.where((a) => a.$1.contains('/v1/tracking')).toList();
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (answers().length < sent && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final all = answers();
  check(all.length == sent,
      'the engine answered every beacon (${all.length}/$sent)');
  final rejected =
      all.where((a) => a.$2 < 200 || a.$2 >= 400).map((a) => a.$2).toList();
  check(rejected.isEmpty,
      'the engine accepts every beacon (rejected: $rejected)');
}

// ---- Carousel slide tracking (schemaVersion 5) ----
//
// A live `slideTracking` replays what an app does with a served Carousel through the SDK's public
// slide helpers, on the creative decoded from the live response: `slideView: n` ->
// `trackSlideView(slides[n-1])`, `slideClick: n` -> `trackSlideClick(slides[n-1], creative)`,
// `slideChange: {slide: n, change: user|automatic}` -> `trackSlideChange(slides[n-1], change)`
// (schemaVersion 12), `fireClick: null|key` -> `fireClick`. `expect.beacons` is the exact ordered list of first-party
// beacons dispatched, each URL mapped back to `{slide, view|click}` by matching the creative's
// slide tracker URLs. `engineAcceptsEveryBeacon` is the pinTracking definition: the engine
// answered every tracking GET and none with a status of 400 or more.

/// Maps a dispatched URL to the beacon the manifest would name for it, or null when it matches no
/// tracker of the creative.
Map<String, dynamic>? describeBeacon(Creative creative, String url) {
  for (final slide in creative.slides) {
    for (final t in slide.tracking?.views ?? const <TrackingItem>[]) {
      if (withoutTimingValues(t.url) == url) {
        return {'slide': slide.position, 'view': t.key};
      }
    }
    for (final t in slide.tracking?.clicks ?? const <TrackingItem>[]) {
      if (withoutTimingValues(t.url) == url) {
        return {'slide': slide.position, 'click': t.key};
      }
    }
  }
  for (final t in creative.tracking.clicks ?? const <TrackingItem>[]) {
    if (withoutTimingValues(t.url) == url) return {'click': t.key};
  }
  return null;
}

Future<void> runSlideTracking(
  Map<String, dynamic> block,
  AdMoai sdk,
  RecordingClient client,
  Creative creative,
  List<String> notes, {
  Duration quietPeriod = const Duration(milliseconds: 1500),
  Duration deadline = const Duration(seconds: 10),
  // False only for an offline creative the SDK never measured a decision for: its beacons carry
  // no pair, so they are the served URLs exactly.
  bool expectPair = true,
}) async {
  final unknownKeys =
      block.keys.where((k) => k != 'steps' && k != 'expect').toList();
  check(unknownKeys.isEmpty,
      'every slideTracking key is one this runner executes (unknown: $unknownKeys)');
  final e = block['expect'] as Map<String, dynamic>;
  final unknownExpect = e.keys
      .where((k) => k != 'beacons' && k != 'engineAcceptsEveryBeacon')
      .toList();
  check(unknownExpect.isEmpty,
      'every slideTracking expect key is one this runner executes (unknown: $unknownExpect)');

  // The decision that served this scenario went through the recorder too; only beacons count.
  client.sent.clear();
  client.answered.clear();
  for (final step in (block['steps'] as List).cast<Map<String, dynamic>>()) {
    if (step['slideView'] is int) {
      final n = step['slideView'] as int;
      check(n >= 1 && n <= creative.slides.length,
          'the creative has a slide $n (got ${creative.slides.length})');
      sdk.trackSlideView(creative.slides[n - 1]);
    } else if (step['slideClick'] is int) {
      final n = step['slideClick'] as int;
      check(n >= 1 && n <= creative.slides.length,
          'the creative has a slide $n (got ${creative.slides.length})');
      sdk.trackSlideClick(creative.slides[n - 1], creative);
    } else if (step.containsKey('slideChange')) {
      final parsed = parseSlideChange(step['slideChange']);
      check(!parsed.isMalformed,
          'a well-formed slideChange step (${parsed.problem})');
      final n = parsed.slide!;
      check(n >= 1 && n <= creative.slides.length,
          'the creative has a slide $n (got ${creative.slides.length})');
      sdk.trackSlideChange(creative.slides[n - 1], parsed.change!);
    } else if (step.containsKey('fireClick')) {
      final key = step['fireClick'];
      if (key is String) {
        sdk.fireClick(creative.tracking, key: key);
      } else {
        sdk.fireClick(creative.tracking);
      }
    } else {
      check(false, 'a slideTracking step this runner executes (got $step)');
    }
  }

  final expectedBeacons =
      (e['beacons'] as List? ?? const []).cast<Map<String, dynamic>>();
  final waitUntil = DateTime.now().add(deadline);
  while (client.sent.length < expectedBeacons.length &&
      DateTime.now().isBefore(waitUntil)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  // So a stray or duplicate beacon arriving late is still caught.
  await Future<void>.delayed(quietPeriod);

  final servedTrackers = [
    for (final slide in creative.slides) ...[
      ...?slide.tracking?.views,
      ...?slide.tracking?.clicks,
    ],
    ...?creative.tracking.clicks,
  ].map((t) => t.url).toList();
  for (final raw in client.sent) {
    check(
        servedTrackers.any((s) =>
            withoutTimingValues(s) == withoutTimingValues(raw) &&
            (isServedPlusPair(raw, s) || (!expectPair && raw == s))),
        'a dispatched beacon is a served URL plus the timing pair, byte for byte (got $raw)');
  }
  final sent = client.sent.map(withoutTimingValues).toList();
  final dispatched = <Map<String, dynamic>>[];
  for (final url in sent) {
    final beacon = describeBeacon(creative, url);
    check(beacon != null,
        'every dispatched beacon is a tracker of the creative (got $url)');
    dispatched.add(beacon!);
  }
  final want = [for (final b in expectedBeacons) _beaconShape(b)];
  final got = [for (final b in dispatched) _beaconShape(b)];
  check(want.length == got.length && _sameOrder(want, got),
      'the first-party beacons, in dispatch order, are $want (got $got)');

  if (e['engineAcceptsEveryBeacon'] == true) {
    final waitAnswers = DateTime.now().add(deadline);
    while (client.answered.length < sent.length &&
        DateTime.now().isBefore(waitAnswers)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final all = List<(String, int)>.of(client.answered);
    check(all.length == sent.length,
        'the engine answered every beacon (${all.length}/${sent.length})');
    final rejected =
        all.where((a) => a.$2 < 200 || a.$2 >= 400).map((a) => a.$2).toList();
    check(rejected.isEmpty,
        'the engine accepts every beacon (rejected: $rejected)');
  }
  notes.add('${sent.length} slide beacon(s): $got');
}

String _beaconShape(Map<String, dynamic> b) =>
    '${b['slide'] ?? '-'}/${b['view'] != null ? 'view:${b['view']}' : 'click:${b['click']}'}';

bool _sameOrder(List<String> a, List<String> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Format? _format(String? raw) {
  switch (raw) {
    case 'native':
      return Format.native;
    case 'video':
      return Format.video;
    default:
      return null;
  }
}

/// Every `expect.creative` key this interpreter executes. A key outside this set FAILS the
/// scenario: a manifest newer than this runner must never pass by being silently ignored.
const knownCreativeExpectKeys = {
  'requireMetadata',
  'priorityIn',
  'requireAdvertiser',
  'requireTemplate',
  'requireContents',
  'journey',
  'formatEquals',
  'deliveryEquals',
  'impressions',
  'matchedPointsAtLeast',
  'matchedPointsEquals',
  'matchedPointsNone',
  'matchedPointsNearestFirst',
  'matchedPointsWellFormed',
  'matchedPointsHaveBeacons',
  'matchedPointsHaveClickUrl',
  'clicksAtLeast',
  'videoEventCount',
  'videoEventKeys',
  'requireVastTagUrl',
  'requireVastXmlDecodes',
  'metadataIsSkippable',
  'skipOffsetSecondsEquals',
  'helperIsSkippable',
  'helperSkipOffsetEquals',
  'endCardModeEquals',
  // schemaVersion 4, shared with the fixture scenarios (test/support/creative_expectations.dart)
  'metadata',
  'templateKey',
  'contentKeys',
  'styleIn',
  'journeyStageKey',
  // schemaVersion 5 (Carousel), shared with the fixture scenarios too
  'slides',
  'clickKeys',
  // schemaVersion 8
  'interactiveExperience',
};

/// Every key of a live scenario this interpreter executes; one outside it FAILS the scenario.
const knownScenarioKeys = {
  'id',
  'title',
  'comment', // documentation for readers, never executed
  'request',
  'expect',
  'pinTracking',
  'slideTracking',
  'latencyPair', // schemaVersion 9
};

/// Keys of `request` this interpreter executes; one outside it FAILS the scenario.
const knownRequestKeys = {
  'apiVersion',
  'placements',
  'custom',
  'session',
  'journeyOpt',
  'distance',
  'device',
  'interactiveExperience', // schemaVersion 7
  'acceptLanguage', // schemaVersion 14
};

/// The SDK `defaultLanguage` for a scenario's `request.acceptLanguage`
/// (schemaVersion 14): absent → the shared language, a language code ("fr",
/// "pt-BR") → that code, set as the SDK's own setting so it goes out as
/// `Accept-Language` through the SDK. There is no "send none" value: an iOS app
/// that sets no language sends the system's languages, so that case has no
/// single outcome across the SDKs and lives in the hand-written suites
/// (adhub#10042). Anything else fails the scenario, an explicit `null`
/// included: only an absent key means the shared language.
String scenarioLanguage(String id, Map<String, dynamic> request) {
  if (!request.containsKey('acceptLanguage')) return e2eLanguage;
  final raw = request['acceptLanguage'];
  check(
      raw is String && _languageCode.hasMatch(raw),
      '$id: request.acceptLanguage must be a language code such as "fr" or '
      '"pt-BR" (got $raw); this runner cannot send a request with no language '
      '(adhub#10042)');
  return raw as String;
}

final _languageCode = RegExp(r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$');

const knownPlacementKeys = {
  'key',
  'count',
  'format',
  'advertiserId',
  'templateId',
};
const knownCustomKeys = {'key', 'value'};
const knownDistanceKeys = {
  'latitude',
  'longitude',
  'radius',
  'limit',
  'bounds',
};
const knownBoundsKeys = {'north', 'south', 'east', 'west'};
const knownDeviceKeys = {'carrier', 'category'};
const knownInteractiveExperienceKeys = {
  'supported',
  'availableAttributeKeys',
  'supportedTypes', // schemaVersion 10
};

/// Top-level `expect` keys this interpreter executes.
const knownExpectKeys = {
  'outcome',
  'error',
  'decisions',
  'decisionsMatchRequest',
  'creativesAtMost',
  'creativesDistinct',
  'creative',
};

/// Offline validation of the parts of a scenario this runner reads. Returns one message per
/// problem; empty means the runner can execute the entry faithfully. A manifest newer than the
/// runner must fail rather than pass by being silently ignored.
List<String> validateScenarioShape(Map<String, dynamic> entry) {
  final problems = <String>[];
  List<String> unknownIn(Object? m, Set<String> known) => m is Map
      ? (m.keys.cast<String>().where((k) => !known.contains(k)).toList()
        ..sort())
      : const [];

  final request = entry['request'];
  if (request is! Map) return ['every scenario has a request object'];
  final unknownRequest = unknownIn(request, knownRequestKeys);
  if (unknownRequest.isNotEmpty) {
    problems.add(
        'every request key is one this runner executes (unknown: $unknownRequest)');
  }
  final placements = request['placements'];
  if (placements is List) {
    for (final p in placements) {
      final u = unknownIn(p, knownPlacementKeys);
      if (u.isNotEmpty) {
        problems.add(
            'every placement key is one this runner executes (unknown: $u)');
      }
    }
  }
  final custom = request['custom'];
  if (custom is List) {
    for (final c in custom) {
      final u = unknownIn(c, knownCustomKeys);
      if (u.isNotEmpty) {
        problems.add(
            'every custom entry key is one this runner executes (unknown: $u)');
      }
      final v = c is Map ? c['value'] : null;
      final ok = v is String || (v is List && v.every((e) => e is String));
      if (!ok) {
        problems.add(
            'request.custom[].value is a string or a list of strings (got $v)');
      }
    }
  }
  final distance = request['distance'];
  if (distance is Map) {
    final u = unknownIn(distance, knownDistanceKeys);
    if (u.isNotEmpty) {
      problems
          .add('every distance key is one this runner executes (unknown: $u)');
    }
    final ub = unknownIn(distance['bounds'], knownBoundsKeys);
    if (ub.isNotEmpty) {
      problems.add(
          'every distance.bounds key is one this runner executes (unknown: $ub)');
    }
  }
  if (request.containsKey('device')) {
    final device = request['device'];
    if (device is! Map) {
      problems.add('request.device is an object (got $device)');
    } else {
      final u = unknownIn(device, knownDeviceKeys);
      if (u.isNotEmpty) {
        problems.add(
            'every request.device key is one this runner executes (unknown: $u)');
      }
      if (device.containsKey('carrier') && device['carrier'] is! String) {
        problems.add(
            'request.device.carrier is a string (got ${device['carrier']})');
      }
      if (device.containsKey('category') &&
          (device['category'] is! String ||
              DeviceCategory.fromWire(device['category'] as String) == null)) {
        problems.add(
            'request.device.category is "phone", "tablet" or "other" (got ${device['category']})');
      }
    }
  }
  final expectCreative =
      entry['expect'] is Map ? (entry['expect'] as Map)['creative'] : null;
  if (expectCreative is Map &&
      expectCreative.containsKey('interactiveExperience')) {
    problems.addAll(_expectInteractiveExperienceProblems(
        expectCreative['interactiveExperience']));
  }
  if (request.containsKey('interactiveExperience')) {
    problems.addAll(_interactiveExperienceProblems(
        request['interactiveExperience'], unknownIn));
  }
  problems.addAll(slideTrackingStepProblems(entry['slideTracking']));
  if (entry.containsKey('latencyPair')) {
    problems.addAll(latencyPairShapeProblems(entry['latencyPair']));
  }
  final unknownExpect = unknownIn(entry['expect'], knownExpectKeys);
  if (unknownExpect.isNotEmpty) {
    problems.add(
        'every expect key is one this runner executes (unknown: $unknownExpect)');
  }
  return problems;
}

/// `expect.creative.interactiveExperience`: `false`, or `{type: string, prefillAttributeKeys?: string[]}`.
/// From schemaVersion 11 `prefillAttributeKeys` may be left out: `{type}` alone asserts the type and
/// that the descriptor carries no prefill attribute keys.
List<String> _expectInteractiveExperienceProblems(Object? claim) {
  if (claim == false) return const [];
  const where = 'expect.creative.interactiveExperience';
  if (claim is! Map) return ['$where is false or an object (got $claim)'];
  final problems = <String>[];
  final unknown = claim.keys
      .where((k) => k != 'type' && k != 'prefillAttributeKeys')
      .toList();
  if (unknown.isNotEmpty) {
    problems.add(
        'every $where key is one this runner executes (unknown: $unknown)');
  }
  if (claim['type'] is! String) {
    problems.add('$where.type is a string (got ${claim['type']})');
  }
  final keys = claim['prefillAttributeKeys'];
  if (claim.containsKey('prefillAttributeKeys') &&
      (keys is! List || keys.any((k) => k is! String))) {
    problems.add(
        '$where.prefillAttributeKeys is a list of strings when present (got $keys)');
  }
  return problems;
}

List<String> _interactiveExperienceProblems(
    Object? ie, List<String> Function(Object?, Set<String>) unknownIn) {
  if (ie is! Map) {
    return ['request.interactiveExperience is an object (got $ie)'];
  }
  final problems = <String>[];
  final u = unknownIn(ie, knownInteractiveExperienceKeys);
  if (u.isNotEmpty) {
    problems.add(
        'every request.interactiveExperience key is one this runner executes (unknown: $u)');
  }
  if (ie['supported'] is! bool) {
    problems.add(
        'request.interactiveExperience.supported is a boolean (got ${ie['supported']})');
  }
  final keys = ie['availableAttributeKeys'];
  if (keys is! List || keys.any((k) => k is! String)) {
    problems.add(
        'request.interactiveExperience.availableAttributeKeys is a list of strings (got $keys)');
  } else {
    for (final k in keys.cast<String>()) {
      if (StandardAttributeKey.fromWire(k) == null) {
        problems.add(
            'request.interactiveExperience.availableAttributeKeys names a standard attribute key the SDK knows (got "$k")');
      }
    }
  }
  if (ie.containsKey('supportedTypes')) {
    final types = ie['supportedTypes'];
    if (types is! List ||
        types.isEmpty ||
        types.any((t) => _declarableType(t) == null)) {
      problems.add(
          'request.interactiveExperience.supportedTypes is a non-empty list of experience types the SDK knows (got $types)');
    } else if (!types.contains(FormExperienceType.leadGeneration.wireName) &&
        keys is List &&
        keys.isNotEmpty) {
      problems.add(
          'request.interactiveExperience.availableAttributeKeys is empty when supportedTypes leaves out lead_generation: only the lead form opt-in carries keys (got $keys)');
    }
  }
  return problems;
}

/// The experience types a scenario declares: `supportedTypes`, or lead forms alone when it is
/// absent (the request every app in the field sent before schemaVersion 10).
Set<FormExperienceType> _scenarioSupportedTypes(Map ie) {
  final types = ie['supportedTypes'];
  if (types == null) return {FormExperienceType.leadGeneration};
  return {for (final t in types as List) _declarableType(t)!};
}

/// The type an app can declare under this name: a form, or a Save to Wallet ad.
FormExperienceType? _declarableType(Object? name) =>
    name == FormExperienceType.saveToWallet.wireName
        ? FormExperienceType.saveToWallet
        : FormExperienceType.fromWire(name);

class _ManifestKeysProvider implements LeadFormValueProvider {
  _ManifestKeysProvider(this.availableKeys);

  @override
  final Set<StandardAttributeKey> availableKeys;

  /// The manifest claims keys only; a live scenario never opens a form, so no value is ever read.
  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
          Set<StandardAttributeKey> keys) async =>
      const <StandardAttributeKey, String>{};
}

/// Applies a scenario's `request.interactiveExperience` through the SDK's public per-type
/// declarations (`enableInteractiveExperiences` for lead forms, `enablePreferenceCollector` for
/// surveys, `enableSaveToWallet` for wallet ads, as `supportedTypes` lists them), never as raw JSON. Absent does nothing. A shape or key the SDK
/// does not know throws a [StateError]: a claim is never silently dropped.
///
/// This SDK version has no form surface yet, so the opt-in never advertises on its own; the runner
/// proves the wire through the public API. The caller resets it with
/// `disableInteractiveExperiences()`, `disablePreferenceCollector()` and
/// `AdMoai.secureSurfaceAvailableForTesting = null`.
void applyScenarioInteractiveExperience(AdMoai sdk, Object? ie) {
  if (ie == null) return;
  final problems = _interactiveExperienceProblems(
      ie,
      (m, known) => m is Map
          ? (m.keys.cast<String>().where((k) => !known.contains(k)).toList()
            ..sort())
          : const []);
  if (problems.isNotEmpty) {
    throw StateError('scenario interpreter error: ${problems.join('; ')}');
  }
  // `supported: false` is the app that never opted in: the SDK sends nothing (IE5).
  if ((ie as Map)['supported'] == false) return;
  final keys = (ie['availableAttributeKeys'] as List)
      .cast<String>()
      .map((k) => StandardAttributeKey.fromWire(k)!)
      .toSet();
  final types = _scenarioSupportedTypes(ie);
  AdMoai.secureSurfaceAvailableForTesting = () => true;
  if (types.contains(FormExperienceType.leadGeneration)) {
    sdk.enableInteractiveExperiences(_ManifestKeysProvider(keys));
  }
  if (types.contains(FormExperienceType.preferenceCollector)) {
    sdk.enablePreferenceCollector();
  }
  if (types.contains(FormExperienceType.saveToWallet)) sdk.enableSaveToWallet();
}

/// Applies a scenario's `request.device` as the app's MANUAL device config, through the SDK's own
/// `setDeviceConfig`, so its carrier normalisation runs. The shape is validated first.
void applyScenarioDevice(AdMoai sdk, Object? device) {
  if (device == null) return;
  final d = device as Map<String, dynamic>;
  sdk.setDeviceConfig(
    carrier: d['carrier'] as String?,
    category: DeviceCategory.fromWire(d['category'] as String?),
  );
}

final _formIdPattern = RegExp(r'^form_[0-9A-HJKMNP-TV-Z]{26}$');
final _preparedVersionIdPattern =
    RegExp(r'^form_version_[0-9A-HJKMNP-TV-Z]{26}$');
final _formInstanceIdPattern =
    RegExp(r'^form_instance_[0-9A-HJKMNP-TV-Z]{26}$');

/// Asserts `expect.creative.interactiveExperience` through the decoded descriptor, never raw JSON.
/// A Lead Generation claim reads [Creative.interactiveExperience]; any other type (a Preference
/// Collector survey) reads [Creative.formExperience], the only public view of it.
void _checkInteractiveExperience(
    Object? claim, Creative creative, DateTime receivedAt, List<String> notes) {
  if (claim is Map && claim['type'] != LeadGenerationExperience.wireType) {
    _checkFormExperience(claim, creative, receivedAt, notes);
    return;
  }
  _checkLeadGenerationExperience(
      claim, creative.interactiveExperience, receivedAt, notes);
}

/// A survey claim is `{type}` alone (schemaVersion 11): a survey descriptor carries no prefill
/// attribute keys, so a claim listing any cannot hold. The closed [InteractiveExperience] gains no
/// case for it: that view stays an [UnsupportedInteractiveExperience] of the same type.
void _checkFormExperience(
    Map claim, Creative creative, DateTime receivedAt, List<String> notes) {
  const where = 'expect.creative.interactiveExperience';
  final wantType = claim['type'];
  final claimed = claim['prefillAttributeKeys'];
  check(claimed == null || (claimed is List && claimed.isEmpty),
      '$where.prefillAttributeKeys is absent or empty for a "$wantType" descriptor, which carries none (got $claimed)');
  final form = creative.formExperience;
  check(form != null,
      '$where: the creative carries a form experience of type "$wantType" (got none)');
  check(form!.type.wireName == wantType,
      '$where.type is "$wantType" (got "${form.type.wireName}")');
  final ie = creative.interactiveExperience;
  check(ie is UnsupportedInteractiveExperience && ie.type == wantType,
      '$where: creative.interactiveExperience stays an UnsupportedInteractiveExperience of type "$wantType" (got $ie)');
  check(_formIdPattern.hasMatch(form.formId),
      '$where.formId matches ${_formIdPattern.pattern} (got ${form.formId})');
  check(_preparedVersionIdPattern.hasMatch(form.preparedVersionId),
      '$where.preparedVersionId matches ${_preparedVersionIdPattern.pattern} (got ${form.preparedVersionId})');
  check(_formInstanceIdPattern.hasMatch(form.formInstanceId),
      '$where.formInstanceId matches ${_formInstanceIdPattern.pattern} (got ${form.formInstanceId})');
  final launch = formExperienceLaunch(form);
  check(launch.launchUrl.isAbsolute,
      '$where.launchUrl is absolute (got ${launch.launchUrl})');
  check(launch.launchUrl.scheme == 'https',
      '$where.launchUrl is https (got ${launch.launchUrl.scheme})');
  check(!launch.launchUrl.hasQuery,
      '$where.launchUrl has no query (got ${launch.launchUrl})');
  check(!launch.launchUrl.hasFragment,
      '$where.launchUrl has no fragment (got ${launch.launchUrl})');
  check(launch.preparationToken.isNotEmpty,
      '$where.preparationToken is non-empty');
  check(form.expiresAt.isAfter(receivedAt),
      '$where.expiresAt ${form.expiresAt.toIso8601String()} is after the response arrived at ${receivedAt.toUtc().toIso8601String()}');
  notes.add(
      '$wantType form ${form.formId}, expires ${form.expiresAt.toIso8601String()}');
}

void _checkLeadGenerationExperience(Object? claim,
    InteractiveExperience? actual, DateTime receivedAt, List<String> notes) {
  const where = 'expect.creative.interactiveExperience';
  if (claim == false) {
    check(actual == null,
        '$where: the creative carries no interactive experience (got $actual)');
    return;
  }
  final want = claim as Map;
  check(
      actual != null, '$where: the creative carries an interactive experience');
  check(actual is! UnsupportedInteractiveExperience,
      '$where: the descriptor is one this SDK can open (got an UnsupportedInteractiveExperience of type ${actual?.type})');
  check(actual is LeadGenerationExperience,
      '$where: the descriptor is a LeadGenerationExperience (got $actual)');
  final lead = actual as LeadGenerationExperience;
  check(lead.type == want['type'],
      '$where.type is "${want['type']}" (got "${lead.type}")');
  final keys = lead.prefillAttributeKeys.map((k) => k.wireName).toList();
  // Absent means "none": a `{type}` claim asserts that no key is prefilled.
  final claimed = want['prefillAttributeKeys'];
  check(
      claimed == null || (claimed is List && claimed.every((k) => k is String)),
      '$where.prefillAttributeKeys is a list of strings when present (got $claimed)');
  final wantKeys = ((claimed as List?) ?? const <String>[]).cast<String>();
  check(
      keys.length == wantKeys.length &&
          [for (var i = 0; i < keys.length; i++) keys[i] == wantKeys[i]]
              .every((same) => same),
      '$where.prefillAttributeKeys is $wantKeys in that order (got $keys)');
  check(_formIdPattern.hasMatch(lead.formId),
      '$where.formId matches ${_formIdPattern.pattern} (got ${lead.formId})');
  check(_preparedVersionIdPattern.hasMatch(lead.preparedVersionId),
      '$where.preparedVersionId matches ${_preparedVersionIdPattern.pattern} (got ${lead.preparedVersionId})');
  check(_formInstanceIdPattern.hasMatch(lead.formInstanceId),
      '$where.formInstanceId matches ${_formInstanceIdPattern.pattern} (got ${lead.formInstanceId})');
  final launch = leadGenerationLaunch(lead);
  check(launch.launchUrl.isAbsolute,
      '$where.launchUrl is absolute (got ${launch.launchUrl})');
  check(launch.launchUrl.scheme == 'https',
      '$where.launchUrl is https (got ${launch.launchUrl.scheme})');
  check(!launch.launchUrl.hasQuery,
      '$where.launchUrl has no query (got ${launch.launchUrl})');
  check(!launch.launchUrl.hasFragment,
      '$where.launchUrl has no fragment (got ${launch.launchUrl})');
  check(launch.preparationToken.isNotEmpty,
      '$where.preparationToken is non-empty');
  check(lead.expiresAt.isAfter(receivedAt),
      '$where.expiresAt ${lead.expiresAt.toIso8601String()} is after the response arrived at ${receivedAt.toUtc().toIso8601String()}');
  notes.add(
      'lead generation form ${lead.formId}, expires ${lead.expiresAt.toIso8601String()}');
}

/// Public seam for the offline unit test of the interpreter.
void assertCreative(
        Creative creative, Map<String, dynamic> e, List<String> notes,
        {DateTime? responseReceivedAt}) =>
    _assertCreative(creative, e, notes, responseReceivedAt: responseReceivedAt);

/// [responseReceivedAt] is when the decision response arrived (default: now), the reference for
/// `interactiveExperience.expiresAt`.
void _assertCreative(
    Creative creative, Map<String, dynamic> e, List<String> notes,
    {DateTime? responseReceivedAt}) {
  final unknown =
      e.keys.where((k) => !knownCreativeExpectKeys.contains(k)).toList();
  check(unknown.isEmpty,
      'every expect.creative key is one this runner executes (unknown: $unknown)');
  if (e.containsKey('metadata')) {
    checkMetadataExpectation(
        'expect.creative', e['metadata'], creative.metadata);
  }
  if (e.containsKey('templateKey')) {
    checkTemplateKey('expect.creative', e['templateKey'], creative);
  }
  if (e.containsKey('contentKeys')) {
    checkContentKeys('expect.creative', e['contentKeys'], creative);
  }
  if (e.containsKey('styleIn')) {
    checkStyleIn('expect.creative', e['styleIn'], creative);
  }
  if (e.containsKey('journeyStageKey')) {
    check(e['journey'] == true,
        'journeyStageKey is only valid with "journey": true');
    checkJourneyStageKey('expect.creative', e['journeyStageKey'], creative);
  }
  if (e.containsKey('slides')) {
    checkSlides('expect.creative', e['slides'], creative);
  }
  if (e.containsKey('clickKeys')) {
    checkClickKeys('expect.creative', e['clickKeys'], creative);
  }
  if (e.containsKey('interactiveExperience')) {
    _checkInteractiveExperience(e['interactiveExperience'], creative,
        responseReceivedAt ?? DateTime.now(), notes);
  }
  if (e['requireMetadata'] == true) {
    final m = creative.metadata;
    check(m != null, 'the creative carries a metadata block');
    check(m!.adId.isNotEmpty, 'metadata.adId is non-empty');
    check(m.creativeId.isNotEmpty, 'metadata.creativeId is non-empty');
    check(m.placementId.isNotEmpty, 'metadata.placementId is non-empty');
    check(m.templateId.isNotEmpty, 'metadata.templateId is non-empty');
    notes.add('metadata: ad=${m.adId} creative=${m.creativeId}');
  }
  final priorityIn = (e['priorityIn'] as List?)?.cast<String>();
  if (priorityIn != null && creative.metadata != null) {
    check(priorityIn.contains(creative.metadata!.priority.value),
        'priority is one of $priorityIn (got ${creative.metadata!.priority.value})');
  }
  if (e['requireAdvertiser'] == true) {
    final a = creative.advertiser;
    check((a.name ?? '').isNotEmpty, 'advertiser.name is non-empty');
    check((a.legalName ?? '').isNotEmpty, 'advertiser.legalName is non-empty');
    check((a.logoUrl ?? '').isNotEmpty, 'advertiser.logoUrl is non-empty');
  }
  if (e['requireTemplate'] == true) {
    check(
        (creative.template?.key ?? '').isNotEmpty, 'template.key is non-empty');
  }
  if (e['requireContents'] == true) {
    check(
        creative.contents.hasContents(), 'the creative carries content fields');
    notes.add('${creative.contents.length} content field(s)');
  }
  if (e['journey'] != null) {
    check(creative.isJourneyAd() == e['journey'],
        'isJourneyAd is ${e['journey']} (got ${creative.isJourneyAd()})');
  }
  if (e['formatEquals'] != null) {
    check(creative.metadata?.format == e['formatEquals'],
        'metadata.format is "${e['formatEquals']}" (got ${creative.metadata?.format})');
  }
  if (e['deliveryEquals'] != null) {
    check(creative.delivery == e['deliveryEquals'],
        'delivery is "${e['deliveryEquals']}" (got ${creative.delivery})');
  }
  switch (e['impressions']) {
    case 'required':
      check((creative.tracking.impressions ?? []).isNotEmpty,
          'an impression URL is exposed');
      break;
    case 'forbidden':
      check((creative.tracking.impressions ?? []).isEmpty,
          'NO engine-side impression URL is exposed (VAST owns it; both would double-count)');
      break;
  }
  // --- Sponsored Pin -------------------------------------------------------------------
  final points = creative.matchedPoints;

  final atLeast = e['matchedPointsAtLeast'] as int?;
  if (atLeast != null) {
    check(points.length >= atLeast,
        'the creative carries at least $atLeast matched point(s) (got ${points.length})');
    notes.add('${points.length} matched point(s)');
  }
  final exactly = e['matchedPointsEquals'] as int?;
  if (exactly != null) {
    check(points.length == exactly,
        'the creative carries exactly $exactly matched point(s) (got ${points.length})');
  }
  if (e['matchedPointsNone'] == true) {
    check(points.isEmpty,
        'the creative carries NO matched points (got ${points.length})');
  }
  if (e['matchedPointsNearestFirst'] == true) {
    var ordered = true;
    for (var i = 1; i < points.length; i++) {
      if (points[i - 1].distance > points[i].distance) ordered = false;
    }
    check(ordered, 'matched points are ordered nearest first');
  }
  if (e['matchedPointsWellFormed'] == true) {
    check(points.isNotEmpty, 'there are matched points to inspect');
    for (final p in points) {
      check(p.id.isNotEmpty, 'point id is non-empty');
      check(p.id.startsWith('advertiser_location_'),
          'point id is an Advertiser Location public id (got ${p.id})');
      check(p.name.isNotEmpty, 'point "${p.id}" has a name');
      check(p.distance >= 0, 'point "${p.name}" has a non-negative distance');
    }
  }
  if (e['matchedPointsHaveBeacons'] == true) {
    check(points.isNotEmpty, 'there are matched points to inspect');
    final seen = <String>{};
    for (final p in points) {
      final t = p.tracking;
      check(t != null, 'point "${p.name}" carries tracking');
      check((t?.views ?? []).isNotEmpty, 'point "${p.name}" has a view beacon');
      check((t?.taps ?? []).isNotEmpty, 'point "${p.name}" has a tap beacon');
      check(
          (t?.clicks ?? []).isNotEmpty, 'point "${p.name}" has a click beacon');
      // A shared beacon would attribute every shop's numbers to whichever the token names.
      for (final item in (t?.views ?? <TrackingItem>[])) {
        check(seen.add(item.url),
            'point "${p.name}" has its own view beacon, not a shared one');
      }
    }
  }
  if (e['matchedPointsHaveClickUrl'] == true) {
    for (final p in points) {
      check((p.clickUrl ?? '').isNotEmpty,
          'point "${p.name}" carries a resolved destination');
    }
  }

  final clicksAtLeast = e['clicksAtLeast'] as int?;
  if (clicksAtLeast != null) {
    final clicks = creative.tracking.clicks ?? [];
    check(clicks.length >= clicksAtLeast,
        'at least $clicksAtLeast click URL(s) exposed (got ${clicks.length})');
  }
  final videoCount = e['videoEventCount'] as int?;
  if (videoCount != null) {
    final events = creative.tracking.videoEvents ?? [];
    check(events.length == videoCount,
        'exactly $videoCount video event URL(s) exposed (got ${events.length}: ${events.map((v) => v.key).toList()})');
  }
  final videoKeys = (e['videoEventKeys'] as List?)?.cast<String>();
  if (videoKeys != null) {
    final actual =
        (creative.tracking.videoEvents ?? []).map((v) => v.key).toSet();
    check(videoKeys.every(actual.contains),
        'video events include $videoKeys (got ${actual.toList()..sort()})');
  }
  if (e['requireVastTagUrl'] == true) {
    check((creative.getVastTagUrl() ?? '').isNotEmpty,
        'a VAST tag URL is exposed');
    check(creative.isVastTagDelivery(),
        'isVastTagDelivery() agrees with the delivery mode');
  }
  if (e['requireVastXmlDecodes'] == true) {
    final b64 = creative.getVastXmlBase64();
    check(b64 != null, 'vast.xmlBase64 is present');
    final xml = utf8.decode(base64Decode(b64!));
    check(xml.contains('<VAST'), 'the decoded payload is a VAST document');
    check(creative.isVastXmlDelivery(),
        'isVastXmlDelivery() agrees with the delivery mode');
  }
  if (e['metadataIsSkippable'] != null) {
    check(creative.metadata?.isSkippable == e['metadataIsSkippable'],
        'metadata.isSkippable is ${e['metadataIsSkippable']} (got ${creative.metadata?.isSkippable})');
  }
  final skipSeconds = e['skipOffsetSecondsEquals'] as int?;
  if (skipSeconds != null) {
    check(creative.metadata?.skipOffsetSeconds == skipSeconds,
        'metadata.skipOffsetSeconds is $skipSeconds (got ${creative.metadata?.skipOffsetSeconds})');
  }
  if (e['helperIsSkippable'] != null) {
    // Proves the helper reads ENGINE metadata rather than falling through to content fields —
    // the Wave 2 fix, which no live scenario exercised until now.
    check(creative.isSkippable() == e['helperIsSkippable'],
        'isSkippable() is ${e['helperIsSkippable']} (got ${creative.isSkippable()})');
  }
  if (e['helperSkipOffsetEquals'] != null) {
    check(creative.getSkipOffset() == e['helperSkipOffsetEquals'],
        'getSkipOffset() is "${e['helperSkipOffsetEquals']}" (got ${creative.getSkipOffset()})');
  }
  if (e['endCardModeEquals'] != null) {
    check(creative.metadata?.endCardMode == e['endCardModeEquals'],
        'metadata.endCardMode is "${e['endCardModeEquals']}" (got ${creative.metadata?.endCardMode})');
  }
}

// §U wire shape (hand-written: needs the built request, not a served response)
//
// Procedural rather than manifest-driven: these assert what the SDK PUTS ON THE WIRE, which the
// declarative interpreter never inspects. `getHttpRequest` builds body and headers without
// sending, so the whole group is offline and deterministic.

void wireShapeGroup(E2eReport report) {
  scenario(report, 'U1',
      'the canonical request body uses the engine\'s canonical key names',
      (notes) async {
    final driver = await newDriver();
    try {
      final request = driver.sdk
          .createRequestBuilder()
          .addPlacement(key: 'home')
          .setUserId('u-1')
          .addGeoTargeting(5128581)
          .addLocationTargeting(latitude: 40.7, longitude: -74.0)
          .addDestinationTargeting(
              latitude: 41.0, longitude: -73.0, minConfidence: 0.8)
          .build();
      final body = driver.sdk.getHttpRequest(request).body ?? '';

      // `minConfidence` is canonical; `min_confidence` is a back-compat alias the engine keeps
      // only for already-fielded SDKs. A new version must not emit the alias.
      check(body.contains('"minConfidence"'),
          'destination uses the canonical camelCase key');
      check(!body.contains('min_confidence'),
          'the legacy snake_case alias is NOT emitted');
      check(body.contains('"placements"'), 'placements are present');
      notes.add('body keys verified against the engine\'s canonical contract');
    } finally {
      driver.dispose();
    }
  });

  scenario(report, 'U2',
      'decision headers carry version, language and the SDK User-Agent',
      (notes) async {
    final driver = await newDriver();
    try {
      final request =
          driver.sdk.createRequestBuilder().addPlacement(key: 'home').build();
      final headers = driver.sdk.getHttpRequest(request).headers ?? {};

      check(headers['X-Decision-Version'] == e2eApiVersion,
          'X-Decision-Version is $e2eApiVersion (got ${headers['X-Decision-Version']})');
      check((headers['User-Agent'] ?? '').startsWith('AdMoaiSDK/'),
          'a User-Agent identifying the SDK is sent (got ${headers['User-Agent']})');
      check(headers['Content-Type'] == 'application/json',
          'Content-Type is application/json');
      notes.add('headers: ${(headers.keys.toList()..sort()).join(', ')}');
    } finally {
      driver.dispose();
    }
  });

  scenario(report, 'U3',
      'omitted optional fields are absent from the body, not sent as null',
      (notes) async {
    final driver = await newDriver();
    try {
      final request =
          driver.sdk.createRequestBuilder().addPlacement(key: 'home').build();
      final body = driver.sdk.getHttpRequest(request).body ?? '';

      // A tolerant engine accepts nulls, but emitting them makes every payload larger and muddies
      // "the publisher did not set this" versus "the publisher cleared this".
      check(!body.contains('"format"'),
          'an unset placement format is omitted entirely');
      check(!body.contains('"count"'), 'an unset count is omitted entirely');
      check(!body.contains('null'),
          'no explicit nulls are emitted anywhere in the body');
      notes.add('no nulls, no unset optional keys');
    } finally {
      driver.dispose();
    }
  });

  scenario(report, 'U4',
      'disabling app and device collection removes those blocks from the wire',
      (notes) async {
    final driver = await newDriver();
    try {
      final request = driver.sdk
          .createRequestBuilder()
          .addPlacement(key: 'home')
          .disableAppCollection()
          .disableDeviceCollection()
          .build();
      final body = driver.sdk.getHttpRequest(request).body ?? '';

      check(!body.contains('"app"'), 'the app block is absent');
      check(!body.contains('"device"'), 'the device block is absent');
      notes.add('app and device omitted on request');
    } finally {
      driver.dispose();
    }
  });

  scenario(
      report, 'U5', 'Journey context reaches the wire as top-level camelCase',
      (notes) async {
    final driver = await newDriver();
    try {
      final session = freshSession('u5');
      final request = driver.sdk
          .createRequestBuilder()
          .addPlacement(key: 'home')
          .setSessionId(session)
          .setJourneyOpt(JourneyOpt.optIn)
          .build();
      final body = driver.sdk.getHttpRequest(request).body ?? '';

      check(body.contains('"sessionId":"$session"'),
          'sessionId is top-level camelCase');
      check(body.contains('"journeyOpt":"in"'),
          'journeyOpt serializes to the wire literal "in"');
      notes.add('journey context verified on the wire');
    } finally {
      driver.dispose();
    }
  });
}
