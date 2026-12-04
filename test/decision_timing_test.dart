import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/decision_timing.dart';
import 'package:admoai/src/interactive/lead_form_controller.dart'
    show leadFormSurfaceId;
import 'package:admoai/src/interactive/secure_form_surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'support/lead_form_support.dart';

/// The scenarios of `lib/src/decision_timing.feature`, one test per scenario,
/// named after it. `every scenario has a test` holds the binding. Mirrors the
/// iOS suite (`DecisionTimingTests.swift`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  hierarchicalLoggingEnabled = true;

  final scenarios = <String>{};

  void scenario(String title, Future<void> Function() body) {
    scenarios.add(title);
    test(title, body);
  }

  test('every scenario has a test', () {
    final titles = File('lib/src/decision_timing.feature')
        .readAsLinesSync()
        .map((l) => l.trim())
        .where((l) => l.startsWith('Scenario:'))
        .map((l) => l.substring('Scenario:'.length).trim())
        .toSet();

    expect(titles, isNotEmpty);
    expect(titles, equals(scenarios));
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('flutter_timezone'), (_) async => 'UTC');
  });

  tearDown(() {
    AdMoai.secureSurfaceAvailableForTesting = null;
    LeadFormSurface.resetSupportForTesting();
  });

  const uuid = r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
      r'[0-9a-f]{12}$';
  const pair = DecisionTiming(42, '11111111-2222-4333-8444-555555555555');

  // --- the answer a mock server sends ----------------------------------------

  /// A served creative whose every first-party URL embeds [n], the way the
  /// engine's per-event token makes them unique per answer. Each URL carries a
  /// percent-encoded token `e`, which must reach the wire untouched.
  Map<String, dynamic> creativeJson(String n, {Object? experience}) {
    String u(String what) => 'https://t.example/$n/$what?e=%2Bab%3D%3D';
    Map<String, String> item(String key, String what) =>
        {'key': key, 'url': u(what)};
    return {
      'contents': [
        {
          'key': 'matched_points',
          'type': 'matched_points',
          'value': [
            {
              'id': 'p1',
              'name': 'P1',
              'latitude': 1,
              'longitude': 1,
              'distance': 1,
              'tracking': {
                'views': [item('default', 'pin-view')],
                'taps': [item('default', 'pin-tap')],
                'clicks': [item('default', 'pin-click')],
              },
            },
          ],
        },
        {
          'key': 'slides',
          'type': 'slides',
          'value': [
            {
              'slideId': 's1',
              'position': 1,
              'contents': <dynamic>[],
              'tracking': {
                'views': [item('slide_view', 'slide-view')],
                'clicks': [item('default', 'slide-click')],
              },
            },
          ],
        },
      ],
      'advertiser': {'name': 'Acme'},
      'tracking': {
        'impressions': [item('default', 'impression')],
        'clicks': [item('default', 'click')],
        'custom': [
          item('expand', 'expand'),
          item('close', 'close'),
          item('asset_tap', 'asset-tap'),
          item('save', 'save'),
        ],
        'videoEvents': [item('start', 'video-start')],
        'completions': [item('done', 'completion')],
        'thirdPartyTrackers': [
          {
            'trackerId': 'imp',
            'eventType': 'impression',
            'url': 'https://agency.example/imp?x=1',
          },
          {
            'trackerId': 'click',
            'eventType': 'click',
            'matchType': 'any',
            'url': 'https://agency.example/click?x=1',
          },
        ],
      },
      if (experience != null) 'interactiveExperience': experience,
    };
  }

  String answerBody(String n, {Object? experience}) => jsonEncode({
        'success': true,
        'data': [
          {
            'placement': 'home',
            'creatives': [creativeJson(n, experience: experience)],
          },
        ],
      });

  /// Every URL [creativeJson] puts in the first-party lists of answer [n].
  List<String> firstPartyOf(String n) => [
        for (final what in [
          'impression',
          'click',
          'expand',
          'close',
          'asset-tap',
          'save',
          'video-start',
          'completion',
          'pin-view',
          'pin-tap',
          'pin-click',
          'slide-view',
          'slide-click',
        ])
          'https://t.example/$n/$what?e=%2Bab%3D%3D',
      ];

  /// An SDK over a mock transport: POSTs are the decision request, answered by
  /// [decision]; every other request is recorded in [beacons].
  ({
    AdMoai sdk,
    List<http.Request> beacons,
    List<LogRecord> logs,
    List<http.Request> decisions,
  }) rig({
    required Future<http.StreamedResponse> Function(http.BaseRequest) decision,
    int beaconStatus = 204,
    Object? beaconError,
  }) {
    final beacons = <http.Request>[];
    final decisions = <http.Request>[];
    final logs = <LogRecord>[];
    final logger = Logger('timing-${scenarios.length}-${beacons.hashCode}')
      ..level = Level.ALL
      ..onRecord.listen(logs.add);
    final client = MockClient.streaming((request, body) async {
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers);
      if (request.method == 'POST') {
        copy.body = await http.ByteStream(body).bytesToString();
        decisions.add(copy);
        return decision(request);
      }
      beacons.add(copy);
      if (beaconError != null) throw beaconError;
      return http.StreamedResponse(const Stream.empty(), beaconStatus);
    });
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
        baseUrl: 'https://mock.api.admoai.com',
        apiVersion: '2025-11-01',
        logger: logger,
      ),
      httpClient: client,
    );
    return (sdk: sdk, beacons: beacons, logs: logs, decisions: decisions);
  }

  Future<http.StreamedResponse> ok(String body) async =>
      http.StreamedResponse(Stream.value(utf8.encode(body)), 200,
          headers: {'content-type': 'application/json'});

  /// An SDK that answers every decision request with answer [n].
  ({
    AdMoai sdk,
    List<http.Request> beacons,
    List<LogRecord> logs,
    List<http.Request> decisions,
  }) serving(String n, {Object? experience}) =>
      rig(decision: (_) => ok(answerBody(n, experience: experience)));

  DecisionRequest requestOf(AdMoai sdk) =>
      (sdk.createRequestBuilder()..addPlacement(key: 'home')).build();

  Future<Creative> ask(AdMoai sdk) async {
    final response = await sdk.requestAds(requestOf(sdk));
    return response.body.data!.single.creatives!.single;
  }

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Only the first-party requests: an impression also fans out to the
  /// third-party trackers.
  List<http.Request> firstPartyOnly(List<http.Request> requests) =>
      requests.where((r) => r.url.host == 't.example').toList();

  Map<String, String> queryOf(http.Request r) => r.url.queryParameters;

  List<String> urls(List<http.Request> requests) =>
      [for (final r in requests) r.url.toString()];

  /// What `appendedTo` adds for the pair of [t].
  String suffixOf(DecisionTiming t) =>
      'sdk_decision_latency_ms=${t.latencyMs}&sdk_decision_request_id='
      '${t.requestId}';

  /// The pair a first-party beacon carries.
  DecisionTiming pairOf(http.Request r) {
    final q = queryOf(r);
    return DecisionTiming(int.parse(q['sdk_decision_latency_ms']!),
        q['sdk_decision_request_id']!);
  }

  // --- BR-1 ---------------------------------------------------------------------

  scenario(
      'the time is measured from handing the request over until the whole body is in memory',
      () async {
    final t = rig(decision: (_) async {
      Stream<List<int>> slow() async* {
        final body = utf8.encode(answerBody('slow'));
        yield body.sublist(0, 20);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        yield body.sublist(20);
      }

      return http.StreamedResponse(slow(), 200,
          headers: {'content-type': 'application/json'});
    });
    final creative = await ask(t.sdk);

    t.sdk.fireImpression(creative.tracking);
    await settle();

    expect(
        int.parse(queryOf(
            firstPartyOnly(t.beacons).single)['sdk_decision_latency_ms']!),
        greaterThanOrEqualTo(300));
  });

  scenario('whole milliseconds are rounded down and never negative', () async {
    expect(wholeMilliseconds(0, 1999), 1);
    expect(wholeMilliseconds(0, 999), 0);
    expect(wholeMilliseconds(1000, 3500), 2);
    expect(wholeMilliseconds(5000, 5000), 0);
    expect(wholeMilliseconds(5000, 4000), 0);
    expect(measuredDecisionTiming(const Duration(microseconds: 2999)).latencyMs,
        2);
  });

  // --- BR-2 ---------------------------------------------------------------------

  scenario('an answer that did not decode carries nothing', () async {
    Future<void> failsWith(Future<http.StreamedResponse> Function() answer,
        {required bool throws}) async {
      final client = AdMoaiClient(
        baseUrl: 'https://mock.api.admoai.com',
        logger: Logger.detached('t'),
        httpClient: MockClient.streaming((_, __) => answer()),
      );
      final request = (AdMoai.forTesting(
                  config: SDKConfig(baseUrl: 'https://mock.api.admoai.com'))
              .createRequestBuilder()
            ..addPlacement(key: 'home'))
          .build();
      await expectLater(
          client.requestDecision(request), throwsA(isA<APIError>()));
    }

    Future<http.StreamedResponse> status(int code, [String body = '']) async =>
        http.StreamedResponse(Stream.value(utf8.encode(body)), code);

    await failsWith(() => status(400, '{"errors":[]}'), throws: true);
    await failsWith(() => status(422), throws: true);
    await failsWith(() => status(500), throws: true);
    await failsWith(() => status(200, 'not json'), throws: true);
    await failsWith(() => throw const SocketException('down'), throws: true);

    // The same client measures an answer that does decode.
    final good = AdMoaiClient(
      baseUrl: 'https://mock.api.admoai.com',
      logger: Logger.detached('t'),
      httpClient: MockClient.streaming((_, __) => ok(answerBody('good'))),
    );
    final response = await good
        .requestDecision(DecisionRequest(placements: [Placement(key: 'home')]));
    expect(decisionTimingOf(response), isNotNull);
    final tracking = response.body.data!.single.creatives!.single.tracking;
    expect(decisionTimingOf(tracking), decisionTimingOf(response));
  });

  // --- BR-3 ---------------------------------------------------------------------

  scenario('every answer gets its own lowercase UUID v4', () async {
    final a = serving('a');
    final b = serving('b');
    final first = await ask(a.sdk);
    final second = await ask(b.sdk);
    a.sdk.fireImpression(first.tracking);
    b.sdk.fireImpression(second.tracking);
    await settle();

    final idA = pairOf(firstPartyOnly(a.beacons).single).requestId;
    final idB = pairOf(firstPartyOnly(b.beacons).single).requestId;
    expect(idA, matches(RegExp(uuid)));
    expect(idB, matches(RegExp(uuid)));
    expect(idA, isNot(idB));
    expect({for (var i = 0; i < 200; i++) newRequestId()}, hasLength(200));
    expect(newRequestId(), matches(RegExp(uuid)));

    // One SDK asking twice gives each answer its own pair.
    final t = serving('same');
    final c1 = await ask(t.sdk);
    final c2 = await ask(t.sdk);
    expect(decisionTimingOf(c1.tracking), isNot(decisionTimingOf(c2.tracking)));
  });

  // --- BR-4 ---------------------------------------------------------------------

  scenario('every first-party event of an answer carries the same pair',
      () async {
    final t = serving('one');
    final creative = await ask(t.sdk);
    final point = creative.matchedPoints.single;
    final slide = creative.slides.single;
    final tracking = creative.tracking;

    t.sdk
      ..fireImpression(tracking)
      ..fireClick(tracking)
      ..fireCustomEvent(tracking, 'save')
      ..fireExpand(tracking)
      ..fireClose(tracking)
      ..fireAssetTap(tracking)
      ..fireVideoEvent(tracking, 'start')
      ..fireCompletion(tracking, key: 'done')
      ..trackPointView(point)
      ..trackPointTap(point)
      ..trackPointClick(point)
      ..trackSlideView(slide)
      ..trackSlideClick(slide, creative);
    await settle();

    final firstParty =
        t.beacons.where((r) => r.url.host == 't.example').toList();
    expect(firstParty, hasLength(13));
    final expectedPair = pairOf(firstParty.first);
    for (final r in firstParty) {
      expect(pairOf(r), expectedPair);
      // The original characters, the token `e` included, are byte-identical.
      expect(r.url.toString(),
          contains('?e=%2Bab%3D%3D&sdk_decision_latency_ms='));
    }
    expect(urls(firstParty).map((u) => u.split('&sdk_decision').first).toSet(),
        firstPartyOf('one').toSet());
  });

  scenario('the values go after the query and before a fragment, once',
      () async {
    expect(pair.appendedTo('https://t.example/p'),
        'https://t.example/p?${suffixOf(pair)}');
    expect(pair.appendedTo('https://t.example/p?e=%2Bab%3D'),
        'https://t.example/p?e=%2Bab%3D&${suffixOf(pair)}');
    expect(pair.appendedTo('https://t.example/p?'),
        'https://t.example/p?${suffixOf(pair)}');
    expect(pair.appendedTo('https://t.example/p?a=1&'),
        'https://t.example/p?a=1&${suffixOf(pair)}');
    expect(pair.appendedTo('https://t.example/p#frag'),
        'https://t.example/p?${suffixOf(pair)}#frag');
    expect(pair.appendedTo('https://t.example/p?a=1#frag?x'),
        'https://t.example/p?a=1&${suffixOf(pair)}#frag?x');
    expect(pair.appendedTo('https://t.example/p?a=1', formLoadMs: 250),
        'https://t.example/p?a=1&${suffixOf(pair)}&sdk_form_load_latency_ms=250');
    expect(pair.appendedTo('https://t.example/p', formLoadMs: -5),
        'https://t.example/p?${suffixOf(pair)}&sdk_form_load_latency_ms=0');

    // A URL that already names a value is sent unchanged, plain or encoded.
    for (final given in [
      'https://t.example/p?sdk_decision_latency_ms=1',
      'https://t.example/p?a=1&sdk_decision_request_id=x',
      'https://t.example/p?sdk_form_load_latency_ms=9&a=1',
      'https://t.example/p?sdk%5Fdecision%5Flatency%5Fms=1',
      'https://t.example/p?a=1&sdk_decision_request_id',
      'https://t.example/p?sdk_decision_latency_ms=1#frag',
    ]) {
      expect(pair.appendedTo(given), given, reason: given);
      expect(pair.appendedTo(given, formLoadMs: 5), given, reason: given);
    }
    // The same name in a fragment is not part of the query.
    expect(pair.appendedTo('https://t.example/p#sdk_decision_latency_ms=1'),
        'https://t.example/p?${suffixOf(pair)}#sdk_decision_latency_ms=1');
    // A `?` inside the query is not the query's start.
    expect(pair.appendedTo('https://h/v1/tracking?e=abc?'),
        'https://h/v1/tracking?e=abc?&${suffixOf(pair)}');
    expect(pair.appendedTo('https://h/v1/tracking?a=1?b=2'),
        'https://h/v1/tracking?a=1?b=2&${suffixOf(pair)}');
    // A malformed percent sequence cannot name one of ours.
    expect(pair.appendedTo('https://t.example/p?%zz=1'),
        'https://t.example/p?%zz=1&${suffixOf(pair)}');
  });

  scenario('a malformed matched point never turns a good answer into an error',
      () async {
    final bad = jsonEncode(creativeJson('bad'))
        .replaceFirst('"distance":1', '"distance":1e401');
    expect(bad, contains('1e401'));
    final body =
        '{"success":true,"data":[{"placement":"home","creatives":[$bad,'
        '${jsonEncode(creativeJson('good'))}]}]}';
    final t = rig(decision: (_) => ok(body));

    final response = await t.sdk.requestAds(requestOf(t.sdk));
    final good = response.body.data!.single.creatives!.last;

    t.sdk.fireImpression(good.tracking);
    await settle();
    expect(pairOf(firstPartyOnly(t.beacons).single),
        decisionTimingOf(good.tracking));
    expect(decisionTimingOf(good.tracking), isNotNull);
  });

  scenario('a malformed pin next to a valid one skips only itself', () async {
    final json = creativeJson('mixed');
    final points = (json['contents'] as List).first['value'] as List;
    // The unreadable pin comes first and has no beacons of its own: only its valid sibling
    // holds the address fired below.
    points.insert(0, {
      'id': 'bad',
      'name': 'Bad',
      'latitude': 1,
      'longitude': 1,
      'distance': 7
    });
    final body = jsonEncode({
      'success': true,
      'data': [
        {
          'placement': 'home',
          'creatives': [json],
        },
      ],
    }).replaceFirst('"distance":7', '"distance":1e401');
    expect(body, contains('1e401'));
    final t = rig(decision: (_) => ok(body));

    await t.sdk.requestAds(requestOf(t.sdk));
    t.sdk.fireTracking('https://t.example/mixed/pin-view?e=%2Bab%3D%3D');
    await settle();

    final fired = firstPartyOnly(t.beacons).single;
    expect(pairOf(fired), isNotNull);
  });

  scenario('every read of the matched points carries the pair', () async {
    final t = serving('reads');
    final creative = await ask(t.sdk);
    final expected = decisionTimingOf(creative.tracking)!;

    final first = creative.matchedPoints.single;
    final second = creative.matchedPoints.single;
    expect(identical(first, second), isFalse);
    expect(decisionTimingOf(first.tracking), expected);
    expect(decisionTimingOf(second.tracking), expected);

    final raw = creative.contents
        .firstWhere((c) => c.key == 'matched_points')
        .value as List;
    (raw.single as Map)['name'] = 'Edited';
    final third = creative.matchedPoints.single;
    expect(third.name, 'Edited');
    expect(decisionTimingOf(third.tracking), expected);
  });

  scenario('a pin or slide view is still reported once per response', () async {
    final t = serving('dedupe');
    final creative = await ask(t.sdk);
    final point = creative.matchedPoints.single;
    final slide = creative.slides.single;

    t.sdk
      ..trackPointView(point)
      ..trackSlideView(slide);
    await settle();
    expect(t.beacons, hasLength(2));
    t.beacons.clear();

    t.sdk
      ..trackPointView(point)
      ..trackPointViews([point, point])
      ..trackSlideView(slide)
      ..trackSlideViews([slide])
      ..trackSlideClick(slide, creative);
    await settle();

    // Only the click is new: the ledgers still key on the original view URLs.
    expect(urls(t.beacons).where((u) => u.contains('/pin-view')), isEmpty);
    expect(urls(t.beacons).where((u) => u.contains('/slide-view')), isEmpty);
    expect(
        urls(t.beacons).where((u) => u.contains('/slide-click')), hasLength(1));
  });

  // --- BR-5 ---------------------------------------------------------------------

  const descriptorWire = 'form_open';

  Map<String, Map<String, dynamic>> fixtures() => leadFormBridgeFixtures();

  String eventUrl(String name) =>
      ((fixtures()['activated']!['payload'] as Map)['events'] as List)
          .cast<Map>()
          .firstWhere((e) => e['name'] == name)['url'] as String;

  /// The Lead Generation descriptor of a served creative; stamped with [timing]
  /// the way an answer that was measured stamps it.
  LeadGenerationExperience descriptor({DecisionTiming? timing}) {
    final creative = Creative.fromJson(
        creativeJson('form', experience: leadFormDescriptorJson()));
    if (timing != null) {
      stampDecisionTiming([
        Decision(placement: 'home', creatives: [creative])
      ], timing);
    }
    return creative.interactiveExperience as LeadGenerationExperience;
  }

  /// A form brought to the point its events can fire, on a clock the test sets.
  Future<FakeRig> formOnClock(
    LeadGenerationExperience d,
    Duration? Function() clock, {
    required void Function() beforePrepared,
  }) async {
    final r = FakeRig(d, fixtures(), DateTime.utc(2026, 11, 12, 15, 0),
        monotonic: clock);
    await r.controller.prepare();
    beforePrepared();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    r.say('prefill_applied');
    r.controller.setVisible(true);
    return r;
  }

  scenario(
      'a lead form event carries the answer\'s pair and how long the form took to load',
      () async {
    var now = const Duration(seconds: 5);
    final r = await formOnClock(descriptor(timing: pair), () => now,
        beforePrepared: () => now += const Duration(milliseconds: 250));

    r.say('event', {'name': descriptorWire});
    r.say('event', {'name': 'form_start'});

    expect(r.fired, [
      '${eventUrl('form_open')}&${suffixOf(pair)}'
          '&sdk_form_load_latency_ms=250',
      '${eventUrl('form_start')}&${suffixOf(pair)}'
          '&sdk_form_load_latency_ms=250',
    ]);
  });

  scenario('a form load that restarts is measured from its latest start',
      () async {
    var now = const Duration(seconds: 5);
    final r = FakeRig(
        descriptor(timing: pair), fixtures(), DateTime.utc(2026, 11, 12, 15, 0),
        monotonic: () => now);
    await r.controller.prepare();
    r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
        SurfaceEventKind.loadFailed, null, const LoadFailure.http(503)));
    expect(r.state, const LeadFormFailed('temporary_failure', true));

    now += const Duration(seconds: 30);
    await r.controller.retry();
    now += const Duration(milliseconds: 120);
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    r.say('prefill_applied');
    r.controller.setVisible(true);
    r.say('event', {'name': descriptorWire});

    expect(r.surface.created, hasLength(2));
    expect(r.fired.single,
        endsWith('&${suffixOf(pair)}&sdk_form_load_latency_ms=120'));
  });

  scenario(
      'a form page that reloads itself before activation reports no form load value',
      () async {
    var now = const Duration(seconds: 5);
    final r = FakeRig(
        descriptor(timing: pair), fixtures(), DateTime.utc(2026, 11, 12, 15, 0),
        monotonic: () => now);
    await r.controller.prepare();
    now += const Duration(milliseconds: 250);
    r.say('bridge_ready');
    r.say('prepared');
    // The page reloads by itself before activation: a second bridge_ready.
    now += const Duration(milliseconds: 900);
    r.say('bridge_ready');
    now += const Duration(milliseconds: 100);
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    r.say('prefill_applied');
    r.controller.setVisible(true);
    r.say('event', {'name': descriptorWire});

    expect(r.fired, ['${eventUrl('form_open')}&${suffixOf(pair)}']);
  });

  scenario(
      'a form that never reached prepared sends the pair without the form load value',
      () async {
    final r = await formOnClock(descriptor(timing: pair), () => null,
        beforePrepared: () {});

    r.say('event', {'name': descriptorWire});

    expect(r.fired.single, '${eventUrl('form_open')}&${suffixOf(pair)}');
  });

  scenario('a form event is retried with the identical address', () async {
    AdMoai.secureSurfaceAvailableForTesting = () => true;
    var attempts = 0;
    final seen = <Uri>[];
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
          baseUrl: 'https://mock.api.admoai.com', apiVersion: '2025-11-01'),
      httpClient: MockClient((r) async {
        seen.add(r.url);
        return http.Response('', ++attempts == 1 ? 503 : 204);
      }),
    )..enableInteractiveExperiences(NoPrefill());
    final surface = FakeSurface();
    sdk.leadFormSurfaceFactoryForTesting = () => surface;
    // The SDK judges expiry on the device clock, so the form must still be open.
    final live = leadFormDescriptorJson()
      ..['expiresAt'] = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 1))
          .toIso8601String();
    final creative = Creative.fromJson(creativeJson('retry', experience: live));
    stampDecisionTiming([
      Decision(placement: 'home', creatives: [creative])
    ], pair);
    final controller = sdk.createLeadFormController(creative,
        presentation: LeadFormPresentation.inline, host: FakeHost())!;
    final page = FakePage(fixtures(), surface)..controller = controller;
    await controller.prepare();
    page
      ..say('bridge_ready')
      ..say('prepared');
    await controller.open();
    page
      ..say('activated')
      ..say('prefill_applied');
    controller.setVisible(true);

    page.say('event', {'name': descriptorWire});
    await Future<void>.delayed(const Duration(milliseconds: 1300));

    expect(seen, hasLength(2));
    expect(seen[1], seen[0]);
    expect(queryOf(http.Request('GET', seen[0]))['sdk_decision_request_id'],
        pair.requestId);
    await controller.dispose();
    sdk.dispose();
  });

  scenario('a form without a pair is reported as the page authorized it',
      () async {
    var now = const Duration(seconds: 5);
    final r = await formOnClock(descriptor(), () => now,
        beforePrepared: () => now += const Duration(milliseconds: 250));

    r.say('event', {'name': descriptorWire});
    r.say('event', {'name': 'form_start'});

    expect(r.fired, [eventUrl('form_open'), eventUrl('form_start')]);
  });

  // --- BR-6 ---------------------------------------------------------------------

  scenario(
      'a URL the app fires by itself carries the pair of the one answer it came from',
      () async {
    final t = serving('mine');
    final creative = await ask(t.sdk);
    final expected = decisionTimingOf(creative.tracking)!;

    for (final url in firstPartyOf('mine')) {
      t.sdk.fireTracking(url);
    }
    await settle();

    expect(t.beacons, hasLength(13));
    for (final r in t.beacons) {
      expect(pairOf(r), expected);
    }
    expect(urls(t.beacons).first,
        '${firstPartyOf('mine').first}&${suffixOf(expected)}');
  });

  scenario(
      'a URL the SDK does not know, or two answers share, is fired as given',
      () async {
    final first = rig(decision: (_) => ok(answerBody('x')));
    final c1 = await ask(first.sdk);
    final sdk = first.sdk;
    // A second answer with the same URLs: now `x` belongs to two answers.
    final second = await (() async {
      final r = await sdk.requestAds(requestOf(sdk));
      return r.body.data!.single.creatives!.single;
    })();
    expect(decisionTimingOf(c1.tracking),
        isNot(decisionTimingOf(second.tracking)));

    sdk.fireTracking('https://t.example/x/impression?e=%2Bab%3D%3D');
    sdk.fireTracking('https://t.example/unknown?e=1');
    await settle();
    expect(urls(first.beacons), [
      'https://t.example/x/impression?e=%2Bab%3D%3D',
      'https://t.example/unknown?e=1',
    ]);

    // The typed helpers still know whose each answer is.
    first.beacons.clear();
    sdk.fireImpression(second.tracking);
    await settle();
    expect(pairOf(firstPartyOnly(first.beacons).single),
        decisionTimingOf(second.tracking));
  });

  scenario('a remembered URL expires after 30 minutes', () async {
    var now = 1000;
    final registry = DecisionTimingRegistry(nowMicros: () => now);
    registry.remember(['https://t/a'], pair);
    expect(registry.timingFor('https://t/a'), pair);
    expect(registry.timingFor('https://t/unknown'), isNull);

    now = 1000 + const Duration(minutes: 30).inMicroseconds;
    expect(registry.timingFor('https://t/a'), pair, reason: 'exactly 30 min');
    now += 1;
    expect(registry.timingFor('https://t/a'), isNull, reason: 'just over');
    expect(registry.length, 0);

    now = 0;
    registry.remember(['https://t/b'], pair);
    now = const Duration(minutes: 29, seconds: 59).inMicroseconds;
    expect(registry.timingFor('https://t/b'), pair, reason: 'just under');

    // A URL that expired is no longer ambiguous: a new answer owns it.
    now = 0;
    final r2 = DecisionTimingRegistry(nowMicros: () => now);
    const other = DecisionTiming(7, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee');
    r2.remember(['https://t/c'], pair);
    now = const Duration(minutes: 31).inMicroseconds;
    r2.remember(['https://t/c'], other);
    expect(r2.timingFor('https://t/c'), other);

    // Two live answers sharing a URL make it ambiguous; the same answer twice
    // does not.
    now = 0;
    final r3 = DecisionTimingRegistry(nowMicros: () => now);
    r3.remember(['https://t/d', 'https://t/e'], pair);
    r3.remember(['https://t/d'], pair);
    r3.remember(['https://t/e'], other);
    expect(r3.timingFor('https://t/d'), pair);
    expect(r3.timingFor('https://t/e'), isNull);
  });

  scenario('each answer\'s association with a URL expires on its own',
      () async {
    var now = 0;
    final registry = DecisionTimingRegistry(nowMicros: () => now);
    const other = DecisionTiming(7, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee');
    int minutes(int m) => Duration(minutes: m).inMicroseconds;

    registry.remember(['https://t/a'], pair);
    now = minutes(20);
    registry.remember(['https://t/a'], other);

    now = minutes(25);
    expect(registry.timingFor('https://t/a'), isNull, reason: 'two live');
    now = minutes(31);
    expect(registry.timingFor('https://t/a'), other, reason: 'first expired');
    now = minutes(51);
    expect(registry.timingFor('https://t/a'), isNull, reason: 'both expired');

    // Remembering the same pair again refreshes its time.
    now = 0;
    final r2 = DecisionTimingRegistry(nowMicros: () => now);
    r2.remember(['https://t/b'], pair);
    now = minutes(20);
    r2.remember(['https://t/b'], pair);
    now = minutes(40);
    expect(r2.timingFor('https://t/b'), pair);

    // Only the newest two distinct pairs are kept per URL.
    now = 0;
    final r3 = DecisionTimingRegistry(nowMicros: () => now);
    const third = DecisionTiming(9, 'cccccccc-bbbb-4ccc-8ddd-eeeeeeeeeeee');
    r3.remember(['https://t/c'], pair);
    now = 1;
    r3.remember(['https://t/c'], other);
    now = 2;
    r3.remember(['https://t/c'], third);
    expect(r3.timingFor('https://t/c'), isNull);
    now = minutes(30) + 1;
    expect(r3.timingFor('https://t/c'), isNull, reason: 'other and third live');
    now = minutes(30) + 2;
    expect(r3.timingFor('https://t/c'), third, reason: 'only third is live');
    now = minutes(30) + 3;
    expect(r3.timingFor('https://t/c'), isNull, reason: 'all expired');
  });

  scenario('the clock of the remembered URLs never changes time base',
      () async {
    var boot = const Duration(seconds: 100);
    final registry = DecisionTimingRegistry(bootClock: () => boot);
    registry.remember(['https://t/a'], pair);
    boot += const Duration(minutes: 1);
    expect(registry.timingFor('https://t/a'), pair);

    // The boot clock stops answering: nothing found, nothing new remembered.
    Duration? failing = const Duration(seconds: 5);
    final r2 = DecisionTimingRegistry(bootClock: () => failing);
    r2.remember(['https://t/a'], pair);
    failing = null;
    expect(r2.timingFor('https://t/a'), isNull);
    r2.remember(['https://t/b'], pair);
    expect(r2.length, 1);
    failing = const Duration(seconds: 6);
    expect(r2.timingFor('https://t/b'), isNull);

    // Unreadable when the registry is created: a stopwatch from then on, and a
    // boot clock that starts answering later is never consulted.
    Duration? lateBoot;
    final r3 = DecisionTimingRegistry(bootClock: () => lateBoot);
    lateBoot = const Duration(days: 9);
    r3.remember(['https://t/c'], pair);
    expect(r3.timingFor('https://t/c'), pair);
  });

  scenario('only the last 1,000 URLs are remembered', () async {
    final registry = DecisionTimingRegistry();
    expect(DecisionTimingRegistry.defaultCapacity, 1000);
    registry.remember([for (var i = 0; i < 1001; i++) 'https://t/$i'], pair);
    expect(registry.length, 1000);
    expect(registry.timingFor('https://t/0'), isNull);
    expect(registry.timingFor('https://t/1'), pair);
    expect(registry.timingFor('https://t/1000'), pair);

    final small = DecisionTimingRegistry(capacity: 2);
    small
      ..remember(['https://t/a'], pair)
      ..remember(['https://t/b'], pair)
      ..remember(['https://t/c'], pair);
    expect(small.timingFor('https://t/a'), isNull);
    expect(small.timingFor('https://t/b'), pair);
  });

  scenario('disposing the SDK forgets every remembered URL association',
      () async {
    final t = serving('gone');
    await ask(t.sdk);
    final url = firstPartyOf('gone').first;

    t.sdk.fireTracking(url);
    await settle();
    expect(t.beacons.single.url.toString(), contains('sdk_decision_'));
    t.beacons.clear();

    t.sdk.dispose();
    t.sdk.fireTracking(url);
    await settle();
    expect(urls(t.beacons), [url]);
  });

  // --- BR-7 ---------------------------------------------------------------------

  scenario(
      'third-party trackers, exported requests and the decision request carry nothing',
      () async {
    final t = serving('tp');
    final creative = await ask(t.sdk);

    t.sdk
      ..fireImpression(creative.tracking)
      ..fireClick(creative.tracking);
    final exported = t.sdk.getHttpRequest(requestOf(t.sdk));
    await settle();

    final thirdParty = t.beacons.where((r) => r.url.host == 'agency.example');
    expect(
        urls(thirdParty.toList()),
        unorderedEquals([
          'https://agency.example/imp?x=1',
          'https://agency.example/click?x=1'
        ]));
    expect(exported.body, isNot(contains('sdk_decision')));
    expect(exported.path, isNot(contains('sdk_decision')));
    expect(t.decisions.single.body, isNot(contains('sdk_decision')));
    expect(t.decisions.single.url.toString(), isNot(contains('sdk_decision')));
    // A third-party URL fired by hand is not remembered either.
    t.beacons.clear();
    t.sdk.fireTracking('https://agency.example/imp?x=1');
    await settle();
    expect(urls(t.beacons), ['https://agency.example/imp?x=1']);
  });

  // --- BR-13 --------------------------------------------------------------------

  scenario('nothing about the timing is ever logged or printed', () async {
    final t = rig(
        decision: (_) => ok(answerBody('log')),
        beaconError: http.ClientException('boom'));
    final creative = await ask(t.sdk);
    t.sdk
      ..fireImpression(creative.tracking)
      ..trackPointView(creative.matchedPoints.single)
      ..fireTracking(firstPartyOf('log').first)
      ..fireTracking('not a url');
    await settle();

    final id = decisionTimingOf(creative.tracking)!.requestId;
    expect(t.logs, isNotEmpty);
    for (final record in t.logs) {
      final text = '${record.message} ${record.error} ${record.object}';
      expect(text, isNot(contains(id)));
      expect(text, isNot(contains('sdk_decision')));
      expect(text, isNot(contains('sdk_form_load')));
    }

    expect(pair.toString(), isNot(contains('42')));
    expect(pair.toString(), isNot(contains(pair.requestId)));
    final printed = [
      creative.tracking.toString(),
      creative.matchedPoints.single.tracking.toString(),
      creative.slides.single.tracking.toString(),
      descriptor(timing: pair).toString(),
    ].join('\n');
    expect(printed, isNot(contains('sdk_decision')));
    expect(printed, isNot(contains(pair.requestId)));
  });

  // --- Public API ---------------------------------------------------------------

  scenario('the models are equal whatever their pair', () async {
    final creative = Creative.fromJson(
        creativeJson('eq', experience: leadFormDescriptorJson()));
    final models = <Object>[
      creative.tracking,
      creative.slides.single.tracking!,
      creative.interactiveExperience!,
    ];
    final before = [for (final m in models) m.hashCode];

    stampDecisionTiming([
      Decision(placement: 'home', creatives: [creative])
    ], pair);

    expect([for (final m in models) m.hashCode], before);
    for (final m in models) {
      expect(m == m, isTrue);
      expect(decisionTimingOf(m), pair);
    }
    expect(decisionTimingOf(creative.matchedPoints.single.tracking), pair);
    // Two stamped copies of one model differ from each other only as before.
    final other = Creative.fromJson(creativeJson('eq'));
    expect(decisionTimingOf(other.tracking), isNull);
    expect(
        const DecisionTiming(1, 'a') == const DecisionTiming(1, 'a'), isTrue);
  });
}
