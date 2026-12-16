import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/interactive/bridge_protocol.dart'
    show BridgeContract;
import 'package:admoai/src/interactive/lead_form_beacon.dart';
import 'package:admoai/src/interactive/lead_form_registry.dart';
import 'package:admoai/src/models/interactive_experience.dart'
    show stampLeadGenerationDeadline;
import 'package:admoai/src/utils/boot_clock.dart';
import 'package:admoai/src/interactive/contract/bridge_messages.g.dart';
import 'package:admoai/src/interactive/lead_form_controller.dart'
    show leadFormActivation, leadFormSurfaceId, leadFormViewOnScreen;
import 'package:admoai/src/interactive/secure_form_surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'support/lead_form_support.dart';

/// The scenarios of `lib/src/interactive/lead_form_controller.feature`, one test
/// per scenario, named after it. `every scenario has a test` holds the binding.
/// The fake surface plays the runtime side of the bridge with the contract
/// pack's fixtures, under `test/fixtures/interactive_experience`, carrying the
/// instance and channel the controller put in the launch URL fragment.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  hierarchicalLoggingEnabled = true;

  const dir = 'test/fixtures/interactive_experience';
  final scenarios = <String>{};

  void scenario(String title, Future<void> Function() body) {
    scenarios.add(title);
    test(title, body);
  }

  Map<String, dynamic> json(String path) =>
      jsonDecode(File('$dir/$path').readAsStringSync()) as Map<String, dynamic>;

  // The lead form's fixtures (the pack's survey variants are not these).
  final fixtures = leadFormBridgeFixtures();
  final descriptorJson = Map<String, dynamic>.from(
      json('creative-descriptor.json')['interactiveExperience'] as Map);
  final token = descriptorJson['preparationToken'] as String;
  final beforeExpiry = DateTime.utc(2026, 11, 12, 15, 0);
  final afterExpiry = DateTime.utc(2026, 11, 12, 15, 20);

  LeadGenerationExperience descriptor() =>
      InteractiveExperience.tryFromJson(descriptorJson)
          as LeadGenerationExperience;

  tearDown(() {
    AdMoai.secureSurfaceAvailableForTesting = null;
    LeadFormSurface.resetSupportForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformLeadFormSurface.channel, null);
  });

  test('every scenario has a test', () {
    final titles = File('lib/src/interactive/lead_form_controller.feature')
        .readAsLinesSync()
        .map((l) => l.trim())
        .where((l) => l.startsWith('Scenario:'))
        .map((l) => l.substring('Scenario:'.length).trim())
        .toSet();

    expect(titles, isNotEmpty);
    expect(titles, equals(scenarios));
  });

  // --- the creative and the SDK ---------------------------------------------

  Creative creativeWith(Object? experience) => Creative.fromJson({
        'contents': [],
        'advertiser': {},
        'tracking': {},
        if (experience != null) 'interactiveExperience': experience,
      });

  AdMoai sdk({
    http.Client? client,
    String? apiVersion = '2025-11-01',
    bool optedIn = true,
  }) {
    final s = AdMoai.forTesting(
      config: SDKConfig(
          baseUrl: 'https://mock.api.admoai.com', apiVersion: apiVersion),
      httpClient: client ?? MockClient((_) async => http.Response('{}', 200)),
    );
    if (optedIn) s.enableInteractiveExperiences(NoPrefill());
    return s;
  }

  // --- one controller over a fake surface -----------------------------------

  FakeRig rig({DateTime? now}) =>
      FakeRig(descriptor(), fixtures, now ?? beforeExpiry);

  Future<FakeRig> prepared() async {
    final r = rig();
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    expect(r.state, isA<LeadFormPrepared>());
    return r;
  }

  Future<FakeRig> readyToShow() async {
    final r = await prepared();
    await r.controller.open();
    r.say('activated');
    r.say('prefill_applied');
    expect(r.state, isA<LeadFormReadyToShow>());
    return r;
  }

  Future<FakeRig> visible() async {
    final r = await readyToShow();
    r.controller.setVisible(true);
    expect(r.state, isA<LeadFormVisible>());
    return r;
  }

  // --- scenarios --------------------------------------------------------------

  scenario('an app that has not opted in gets no controller', () async {
    AdMoai.secureSurfaceAvailableForTesting = () => true;
    final host = FakeHost();
    final creative = creativeWith(descriptorJson);

    expect(
        sdk(optedIn: false).createLeadFormController(creative,
            presentation: LeadFormPresentation.inline, host: host),
        isNull);

    // Opting in on a device that hosts the form gives a controller.
    final controller = sdk().createLeadFormController(creative,
        presentation: LeadFormPresentation.fullScreen, host: host);
    expect(controller, isNotNull);
    expect(controller!.presentation, LeadFormPresentation.fullScreen);
    expect(controller.formInstanceId, descriptorJson['formInstanceId']);
    expect(controller.state.value, isA<LeadFormIdle>());

    // Withdrawing the opt-in takes it away again.
    final s = sdk()..disableInteractiveExperiences();
    expect(
        s.createLeadFormController(creative,
            presentation: LeadFormPresentation.inline, host: host),
        isNull);
  });

  scenario(
      'an app on a device without the secure surface does not advertise Lead Generation',
      () async {
    final calls = <String>[];
    Future<void> advertises(Object? Function() answer, bool expected) async {
      LeadFormSurface.resetSupportForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PlatformLeadFormSurface.channel, (c) async {
        calls.add(c.method);
        return answer();
      });
      final sent = <http.Request>[];
      final s = sdk(client: MockClient((r) async {
        sent.add(r);
        return http.Response('{"success":true,"data":[]}', 200);
      }));
      await s.requestAds((s.createRequestBuilder()
            ..addPlacement(key: 'ride_summary_banner'))
          .build());
      final body = jsonDecode(sent.single.body) as Map<String, dynamic>;
      expect(body.containsKey('interactiveExperience'), expected);
      // Neither does a controller exist on a device that cannot host the form.
      expect(
          s.createLeadFormController(creativeWith(descriptorJson),
                  presentation: LeadFormPresentation.inline,
                  host: FakeHost()) !=
              null,
          expected);
    }

    await advertises(() => false, false);
    await advertises(
        () => throw PlatformException(code: 'create_failed'), false);
    await advertises(() => 'not a bool', false);
    await advertises(() => true, true);
    expect(calls.toSet(), {'isSupported'});
  });

  scenario('a creative without a usable descriptor gets no controller',
      () async {
    AdMoai.secureSurfaceAvailableForTesting = () => true;
    final s = sdk();
    for (final experience in <Object?>[
      null,
      {'type': 'quiz'},
      Map<String, dynamic>.from(descriptorJson)..remove('preparationToken'),
      Map<String, dynamic>.from(descriptorJson)
        ..['launchUrl'] = 'http://forms.example.com/',
    ]) {
      expect(
          s.createLeadFormController(creativeWith(experience),
              presentation: LeadFormPresentation.inline, host: FakeHost()),
          isNull,
          reason: '$experience');
    }
  });

  scenario(
      'the launch URL carries the instance and channel in its fragment and never the token',
      () async {
    final r = rig();

    await r.controller.prepare();

    final url = r.surface.created.single.url;
    expect(r.surface.created.single.id, leadFormSurfaceId(r.controller));
    expect(url.scheme, 'https');
    expect(url.host, Uri.parse(descriptorJson['launchUrl'] as String).host);
    expect(url.path, Uri.parse(descriptorJson['launchUrl'] as String).path);
    expect(url.hasQuery, isFalse);
    expect(Uri.splitQueryString(url.fragment), {
      'instanceId': descriptorJson['formInstanceId'],
      'channel': r.channel,
    });
    expect(r.channel, matches(RegExp(r'^[A-Za-z0-9_-]{32}$')));
    expect(url.toString(), isNot(contains(token)));
    expect(url.toString().contains('token'), isFalse);
    // Two controllers never share a channel.
    final other = rig();
    await other.controller.prepare();
    expect(other.channel, isNot(r.channel));
  });

  scenario('preparing loads the form hidden and stops before activation',
      () async {
    final r = rig();

    await r.controller.prepare();
    expect(r.state, isA<LeadFormPreparing>());
    expect(r.sent, isEmpty);
    r.say('bridge_ready');
    expect(r.sent, ['initialize']);
    r.say('prepared');

    expect(r.state, isA<LeadFormPrepared>());
    final init = r.posted('initialize');
    expect(init['payload'], {
      'preparationToken': token,
      'presentation': 'inline',
    });
    expect(init['instanceId'], descriptorJson['formInstanceId']);
    expect(init['channel'], r.channel);
    expect(r.sent, isNot(contains('activate')));

    final full = FakeRig(descriptor(), fixtures, beforeExpiry,
        presentation: LeadFormPresentation.fullScreen);
    await full.controller.prepare();
    full.say('bridge_ready');
    expect(full.posted('initialize')['payload']['presentation'], 'full_screen');
  });

  scenario(
      'opening a prepared form activates it, prefills and makes it ready to show',
      () async {
    final r = await prepared();

    await r.controller.open();
    expect(r.state, isA<LeadFormActivating>());
    expect(r.sent, ['initialize', 'activate']);
    r.say('activated');
    expect(r.posted('prefill')['payload'], {'values': <String, Object?>{}});
    expect(r.state, isA<LeadFormActivating>());
    r.say('prefill_applied');

    expect(r.state, isA<LeadFormReadyToShow>());
    final activation = leadFormActivation(r.controller)!;
    final activated = fixtures['activated']!['payload'] as Map;
    expect(activation['formVersionId'], activated['formVersionId']);
    expect(activation['requestedAttributeKeys'],
        activated['requestedAttributeKeys']);
    expect(activation['events'], activated['events']);
  });

  scenario('a form becomes visible only when the app says it is on screen',
      () async {
    final r = await readyToShow();
    expect(r.sent, isNot(contains('became_visible')));

    r.controller.setVisible(true);
    r.controller.setVisible(true);

    expect(r.state, isA<LeadFormVisible>());
    expect(r.sent.where((t) => t == 'became_visible'), hasLength(1));

    // Telling the app is visible before the form is ready is remembered.
    final early = await prepared();
    early.controller.setVisible(true);
    expect(early.state, isA<LeadFormPrepared>());
    await early.controller.open();
    early.say('activated');
    early.say('prefill_applied');
    expect(early.state, isA<LeadFormVisible>());
    expect(early.sent.last, 'became_visible');
  });

  scenario(
      'tapping before preparation finished opens the form once it is ready',
      () async {
    final r = rig();
    await r.controller.prepare();
    expect(r.state, isA<LeadFormPreparing>());

    await r.controller.open();
    expect(r.sent, isEmpty);
    r.say('bridge_ready');
    r.say('prepared');

    expect(r.state, isA<LeadFormActivating>());
    expect(r.sent, ['initialize', 'activate']);
    expect(r.surface.created, hasLength(1));
  });

  scenario('preparing or opening twice never creates a second form', () async {
    final r = rig();

    await r.controller.prepare();
    await r.controller.prepare();
    await r.controller.open();
    await r.controller.open();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    await r.controller.open();
    await r.controller.prepare();

    expect(r.surface.created, hasLength(1));
    expect(r.sent.where((t) => t == 'activate'), hasLength(1));
    expect(r.sent.where((t) => t == 'initialize'), hasLength(1));

    // Opening straight from idle starts the preparation once.
    final fromIdle = rig();
    await fromIdle.controller.open();
    await fromIdle.controller.open();
    expect(fromIdle.surface.created, hasLength(1));
  });

  scenario('hiding and showing again keeps the same form', () async {
    final r = await visible();

    r.controller.setVisible(false);
    r.controller.setVisible(false);
    expect(r.state, isA<LeadFormVisible>());
    r.controller.setVisible(true);

    expect(r.surface.created, hasLength(1));
    expect(r.surface.destroyed, isEmpty);
    expect(r.sent.skip(r.sent.indexOf('became_visible')), [
      'became_visible',
      'became_hidden',
      'became_visible',
    ]);
    expect(r.state, isA<LeadFormVisible>());
  });

  scenario('a preparation that expired never opens', () async {
    final r = rig(now: afterExpiry);

    await r.controller.open();

    expect(r.state, isA<LeadFormExpired>());
    expect(r.surface.created, isEmpty);
    expect(r.sent, isEmpty);

    // Prepared in time but opened too late.
    var now = beforeExpiry;
    final late =
        FakeRig(descriptor(), fixtures, beforeExpiry, clock: () => now);
    await late.controller.prepare();
    late.say('bridge_ready');
    late.say('prepared');
    now = afterExpiry;
    final sentBefore = late.sent.length;
    await late.controller.open();
    expect(late.state, isA<LeadFormExpired>());
    expect(late.sent, hasLength(sentBefore));

    final prepareLate = rig(now: afterExpiry);
    await prepareLate.controller.prepare();
    expect(prepareLate.state, isA<LeadFormExpired>());
    expect(prepareLate.surface.created, isEmpty);
  });

  scenario('a preparation that expires while the form is loading never opens',
      () async {
    var now = beforeExpiry;
    final r = FakeRig(descriptor(), fixtures, beforeExpiry, clock: () => now);
    await r.controller.prepare();
    await r.controller.open();
    expect(r.state, isA<LeadFormPreparing>());

    r.say('bridge_ready');
    now = afterExpiry;
    r.say('prepared');

    expect(r.state, isA<LeadFormExpired>());
    expect(r.sent, ['initialize']);
  });

  scenario('a retryable preparation failure can be retried in the same view',
      () async {
    final r = rig();
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepare_failed');
    expect(r.state, const LeadFormFailed('temporary_failure', true));

    await r.controller.retry();

    expect(r.state, isA<LeadFormPreparing>());
    expect(r.sent, ['initialize', 'retry_prepare']);
    expect(r.surface.created, hasLength(1));
    expect(r.surface.destroyed, isEmpty);
    r.say('prepared');
    expect(r.state, isA<LeadFormPrepared>());
  });

  scenario('a retryable activation failure retries activation', () async {
    final r = await prepared();
    await r.controller.open();
    r.say('prepare_failed');
    expect(r.state, const LeadFormFailed('temporary_failure', true));

    await r.controller.retry();

    expect(r.sent, ['initialize', 'activate', 'activate']);
    expect(r.state, isA<LeadFormActivating>());
    expect(r.surface.created, hasLength(1));
  });

  scenario('a failure that cannot be retried ends the controller', () async {
    final r = await prepared();

    r.say('fatal_error');

    expect(r.state, const LeadFormFailed('revoked', false));
    await r.controller.retry();
    expect(r.state, const LeadFormFailed('revoked', false));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
    // A non-retryable prepare failure does not retry either.
    final p = rig();
    await p.controller.prepare();
    p.say('bridge_ready');
    p.say('prepare_failed', {'errorCode': 'unauthorized', 'retryable': false});
    await p.controller.retry();
    expect(p.state, const LeadFormFailed('unauthorized', false));
    expect(p.sent, ['initialize']);
    // An expired preparation is its own state, never a failure to retry.
    final e = rig();
    await e.controller.prepare();
    e.say('bridge_ready');
    e.say('prepare_failed', {'errorCode': 'expired', 'retryable': true});
    expect(e.state, isA<LeadFormExpired>());
  });

  scenario('the form reports a submission in progress and its outcome',
      () async {
    final r = await visible();
    final states = <LeadFormState>[];
    r.controller.state.addListener(() => states.add(r.state));

    r.say('submitting');
    r.say('submitted');

    expect(states, [
      isA<LeadFormSubmitting>(),
      LeadFormSubmitted('lead_01KG000000000000000000W001',
          DateTime.utc(2026, 11, 12, 15, 4, 5)),
    ]);
    expect((r.state as LeadFormSubmitted).submittedAt.isUtc, isTrue);
  });

  scenario('a failed submission keeps the same form for a retry', () async {
    final r = await visible();
    r.say('submitting');
    expect(r.state, isA<LeadFormSubmitting>());

    r.say('submit_failed');

    expect(r.state, isA<LeadFormVisible>());
    expect(r.surface.created, hasLength(1));
    expect(r.surface.destroyed, isEmpty);
    r.say('submitting');
    r.say('submitted');
    expect(r.state, isA<LeadFormSubmitted>());
  });

  scenario('the form asks to close', () async {
    final r = await visible();

    r.say('request_close');

    expect(r.host.closes, [r.controller]);
    expect(r.state, isA<LeadFormVisible>());
  });

  scenario('the system back goes back one stage inside the same form',
      () async {
    final r = await visible();

    expect(r.controller.handleBack(), isTrue);

    expect(r.sent.last, 'back');
    expect(r.posted('back')['payload'], isEmpty,
        reason: 'the app never names a stage');
    expect(r.surface.created, hasLength(1));
    expect(r.surface.destroyed, isEmpty);
    expect(r.state, isA<LeadFormVisible>());
    expect(r.host.closes, isEmpty);
    r.say('submitting');
    expect(r.controller.handleBack(), isTrue, reason: 'the page ignores it');
    r.say('submitted');
    expect(r.controller.handleBack(), isTrue);
    expect(r.sent.where((t) => t == 'back'), hasLength(3));
  });

  scenario('the system back is not handled before the form is visible',
      () async {
    final r = await readyToShow();
    final before = List<String>.of(r.sent);

    expect(r.controller.handleBack(), isFalse);

    expect(r.sent, before);
    expect(r.state, isA<LeadFormReadyToShow>());
  });

  scenario('the system back is ignored after the controller is disposed',
      () async {
    final r = await visible();
    await r.controller.dispose();
    final before = List<String>.of(r.sent);

    expect(r.controller.handleBack(), isFalse);

    expect(r.sent, before);
    expect(r.sent.last, 'dispose');
  });

  scenario('the form asks to close in answer to back', () async {
    final r = await visible();

    expect(r.controller.handleBack(), isTrue);
    r.say('request_close');

    expect(r.host.closes, [r.controller]);
    expect(r.state, isA<LeadFormVisible>());
    expect(r.surface.destroyed, isEmpty);
  });

  scenario('the system back leaves a form the app has hidden to the app',
      () async {
    final r = await visible();
    r.controller.setVisible(false);
    final before = List<String>.of(r.sent);

    expect(r.controller.handleBack(), isFalse);

    expect(r.sent, before);
    expect(before.last, 'became_hidden');
  });

  Widget routes(LeadFormController controller) => WidgetsApp(
        color: const Color(0xFFFFFFFF),
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings, pageBuilder: (c, _, __) => builder(c)),
        onGenerateRoute: (_) => null,
        onGenerateInitialRoutes: (_) => [
          PageRouteBuilder<void>(
              pageBuilder: (_, __, ___) => const Text('home')),
          PageRouteBuilder<void>(
              pageBuilder: (_, __, ___) =>
                  LeadFormView(controller: controller)),
        ],
      );

  const backOnVisible =
      'the system back on a visible form goes to the form and does not leave the screen';
  scenarios.add(backOnVisible);
  testWidgets(backOnVisible, (tester) async {
    final r = (await tester.runAsync(visible))!;
    await tester.pumpWidget(routes(r.controller));
    expect(find.text('home'), findsNothing, reason: 'the form screen is top');
    final before = r.sent.length;

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(r.sent.skip(before), ['back']);
    expect(find.byType(LeadFormView), findsOneWidget);
    await tester.runAsync(r.controller.dispose);
  });

  const backOnHidden =
      'the system back on a form that is not visible leaves the screen';
  scenarios.add(backOnHidden);
  testWidgets(backOnHidden, (tester) async {
    final r = (await tester.runAsync(readyToShow))!;
    await tester.pumpWidget(routes(r.controller));
    final before = r.sent.length;

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(r.sent.length, before);
    expect(find.byType(LeadFormView), findsNothing);
    await tester.runAsync(r.controller.dispose);
  });

  scenario('the privacy policy link goes to the app, never inside the form',
      () async {
    final r = await visible();

    r.say('request_external_url');

    final privacy = Uri.parse(
        (fixtures['request_external_url']!['payload'] as Map)['url'] as String);
    expect(r.host.links,
        [(r.controller, LeadFormLinkPurpose.privacyPolicy, privacy)]);
    expect(r.surface.created, hasLength(1));
    expect(r.sent.last, 'became_visible', reason: 'nothing sent to navigate');
  });

  scenario('the website link is refused before a submission', () async {
    final r = await visible();

    r.say('request_external_url', {
      'purpose': 'website_cta',
      'url': 'https://advertiser.example.invalid/',
    });
    r.say('submitting');
    r.say('request_external_url', {
      'purpose': 'website_cta',
      'url': 'https://advertiser.example.invalid/',
    });

    expect(r.host.links, isEmpty);
  });

  scenario('the website link goes to the app after a submission', () async {
    final r = await visible();
    r.say('submitting');
    r.say('submitted');

    r.say('request_external_url', {
      'purpose': 'website_cta',
      'url': 'https://advertiser.example.invalid/',
    });

    expect(r.host.links, [
      (
        r.controller,
        LeadFormLinkPurpose.websiteCta,
        Uri.parse('https://advertiser.example.invalid/')
      ),
    ]);
  });

  scenario('a page that reloads after activation fails the controller',
      () async {
    final r = await visible();

    r.say('bridge_ready');

    expect(r.state, const LeadFormFailed('reloaded', false));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
    expect(r.sent.where((t) => t == 'initialize'), hasLength(1));
  });

  scenario('A form that is navigated away after it opened fails', () async {
    final r = await visible();

    r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
        SurfaceEventKind.loadFailed, null, const LoadFailure.blocked()));

    expect(r.state, const LeadFormFailed('navigation_blocked', false));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
    await r.controller.retry();
    expect(r.state, const LeadFormFailed('navigation_blocked', false));
    expect(r.surface.created, hasLength(1));
  });

  scenario('a form the engine does not serve fails without retry', () async {
    for (final status in [404, 400, 401, 403, 410, 499]) {
      final r = rig();
      await r.controller.prepare();

      r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
          SurfaceEventKind.loadFailed, null, LoadFailure.http(status)));

      expect(r.state, const LeadFormFailed('form_not_available', false),
          reason: 'HTTP $status');
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
      await r.controller.retry();
      expect(r.state, const LeadFormFailed('form_not_available', false));
      expect(r.surface.created, hasLength(1));
    }
  });

  scenario('a form page that errors before it reports ready can be retried',
      () async {
    for (final failure in [
      const LoadFailure.http(500),
      const LoadFailure.http(503),
      const LoadFailure.http(429),
      const LoadFailure.http(408),
      const LoadFailure.network(),
      null,
    ]) {
      final r = rig();
      await r.controller.prepare();

      r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
          SurfaceEventKind.loadFailed, null, failure));
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      await r.controller.retry();

      expect(r.state, isA<LeadFormPreparing>());
      expect(r.surface.created, hasLength(2));
    }
  });

  scenario('a load error after the form reported ready changes nothing',
      () async {
    final r = rig();
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    expect(r.state, isA<LeadFormPrepared>());

    for (final failure in [
      const LoadFailure.http(404),
      const LoadFailure.http(500),
      const LoadFailure.network(),
      null,
    ]) {
      r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
          SurfaceEventKind.loadFailed, null, failure));
      expect(r.state, isA<LeadFormPrepared>());
    }
    expect(r.surface.destroyed, isEmpty);
  });

  const backFollowsVisibility =
      "the system back follows the form's visibility while it is shown";
  scenarios.add(backFollowsVisibility);
  testWidgets(backFollowsVisibility, (tester) async {
    final r = (await tester.runAsync(visible))!;
    await tester.pumpWidget(routes(r.controller));
    expect(find.text('home'), findsNothing, reason: 'the form screen is top');

    r.controller.setVisible(false);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(LeadFormView), findsNothing);
    await tester.runAsync(r.controller.dispose);
  });

  scenario('disposing ends the form and ignores everything after', () async {
    final r = await visible();
    final seen = <LeadFormState>[];
    r.controller.state.addListener(() => seen.add(r.state));

    await r.controller.dispose();
    await r.controller.dispose();
    for (final type in [
      'request_close',
      'request_external_url',
      'submitting',
      'fatal_error',
      'bridge_ready',
    ]) {
      r.say(type);
    }
    r.surface.emit(SurfaceEvent(
        leadFormSurfaceId(r.controller), SurfaceEventKind.renderGone));
    r.controller.setVisible(false);
    await r.controller.open();
    await r.controller.retry();

    expect(r.sent.last, 'dispose');
    expect(r.sent.where((t) => t == 'dispose'), hasLength(1));
    expect(r.state, isA<LeadFormDisposed>());
    expect(seen, [isA<LeadFormDisposed>()], reason: 'notified once');
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
    expect(r.host.closes, isEmpty);
    expect(r.host.links, isEmpty);
  });

  scenario(
      'a form disposed by a listener while it publishes stays disposed and sends nothing more',
      () async {
    final r = await prepared();
    // The page reloaded before activation: the controller starts over and
    // publishes Preparing, and a listener disposes the form right then.
    r.controller.state.addListener(() {
      if (r.state is LeadFormPreparing) unawaited(r.controller.dispose());
    });

    r.say('bridge_ready');
    await pumpEventQueue();

    expect(r.state, isA<LeadFormDisposed>());
    expect(r.sent.where((t) => t == 'initialize'), hasLength(1),
        reason: 'only the first initialize');
    expect(r.sent.where((t) => t == 'dispose'), hasLength(1));
  });

  scenario(
      'a listener that shows the form as soon as it is ready to show sends became_visible once',
      () async {
    final r = await prepared();
    await r.controller.open();
    r.say('activated');
    r.controller.state.addListener(() {
      if (r.state is LeadFormReadyToShow) r.controller.setVisible(true);
    });

    r.say('prefill_applied');

    expect(r.state, isA<LeadFormVisible>());
    expect(r.sent.where((t) => t == 'became_visible'), hasLength(1));
  });

  scenario('a prefill the app cannot send fails the form without retry',
      () async {
    // A contract whose envelope fits every message but a prefill that carries
    // a value: the session refuses to encode it, so the app cannot send it.
    final bridge = jsonDecode(bridgeMessagesJson) as Map<String, dynamic>
      ..['maxMessageBytes'] = 1000;
    final tight = BridgeContract.parse(
        jsonEncode(bridge), standardFieldsJson, errorCodesJson);
    const keys = {
      StandardAttributeKey.firstName,
      StandardAttributeKey.lastName,
      StandardAttributeKey.fullName,
      StandardAttributeKey.email,
      StandardAttributeKey.phone,
    };
    final r = FakeRig(descriptor(), fixtures, beforeExpiry,
        contract: tight,
        provider: ScriptedProvider(
            (_) async => {
                  for (final key in keys) key: 'a' * 250,
                },
            keys: keys));
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();

    r.say('activated', {
      'requestedAttributeKeys': [for (final key in keys) key.wireName]
    });
    await pumpEventQueue();

    expect(r.sent, isNot(contains('prefill')));
    expect(r.state, const LeadFormFailed('bridge_error', false));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
  });

  scenario("the controller's description never shows the preparation token",
      () async {
    final r = await prepared();
    final logs = r.logs;

    final texts = [
      r.controller.toString(),
      r.state.toString(),
      for (final s in <LeadFormState>[
        LeadFormIdle(),
        LeadFormPreparing(),
        LeadFormPrepared(),
        LeadFormActivating(),
        LeadFormReadyToShow(),
        LeadFormVisible(),
        LeadFormSubmitting(),
        LeadFormSubmitted('lead_1', DateTime.utc(2026)),
        LeadFormFailed('x', true),
        LeadFormExpired(),
        LeadFormDisposed(),
      ])
        s.toString(),
      descriptor().toString(),
    ];
    for (final t in texts) {
      expect(t, isNot(contains(token)));
      expect(t, isNot(contains('index.html')));
    }
    expect(r.controller.toString(), contains('formInstanceId'));
    expect(logs.join('\n'), isNot(contains(token)));
  });

  // --- form events through the SDK's own tracking transport -------------------

  String eventUrl(String name) =>
      ((fixtures['activated']!['payload'] as Map)['events'] as List)
          .cast<Map>()
          .firstWhere((e) => e['name'] == name)['url'] as String;

  /// An SDK whose tracking transport records every GET, and a rig whose
  /// controller fires through it.
  ({
    AdMoai sdk,
    List<Uri> beacons,
    List<LogRecord> logs,
    FakeRig rig,
  }) trackedRig({Object? failWith}) {
    final beacons = <Uri>[];
    final logs = <LogRecord>[];
    final logger = Logger('lead-events-${scenarios.length}')
      ..level = Level.ALL
      ..onRecord.listen(logs.add);
    final s = AdMoai.forTesting(
      config: SDKConfig(baseUrl: 'https://mock.api.admoai.com', logger: logger),
      httpClient: MockClient((r) async {
        beacons.add(r.url);
        if (failWith != null) throw failWith;
        return http.Response('', 204);
      }),
    );
    final r = FakeRig(descriptor(), fixtures, beforeExpiry,
        fireTracking: s.fireTracking);
    return (sdk: s, beacons: beacons, logs: logs, rig: r);
  }

  Future<void> bringToVisible(FakeRig r) async {
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    r.say('prefill_applied');
    r.controller.setVisible(true);
    expect(r.state, isA<LeadFormVisible>());
  }

  scenario('each form event activation authorized is reported once', () async {
    final t = trackedRig();
    await bringToVisible(t.rig);

    t.rig.say('event', {'name': 'form_open'});
    t.rig.say('event', {'name': 'form_open'});
    t.rig.say('event', {'name': 'form_start'});
    await pumpEventQueue();

    expect([for (final u in t.beacons) u.toString()],
        [eventUrl('form_open'), eventUrl('form_start')]);
  });

  scenario('an event activation did not authorize is not reported', () async {
    final t = trackedRig();
    await t.rig.controller.prepare();
    t.rig.say('bridge_ready');
    t.rig.say('prepared');
    await t.rig.controller.open();
    t.rig.say('activated', {
      'events': [
        {'name': 'form_open', 'url': eventUrl('form_open')},
      ],
    });
    t.rig.say('prefill_applied');
    t.rig.controller.setVisible(true);

    t.rig.say('event', {'name': 'form_start'});
    await pumpEventQueue();
    expect(t.beacons, isEmpty);

    t.rig.say('event', {'name': 'form_open'});
    await pumpEventQueue();
    expect([for (final u in t.beacons) u.toString()], [eventUrl('form_open')]);
  });

  scenario("the creative's click is never fired by the form", () async {
    final t = trackedRig();
    await bringToVisible(t.rig);

    t.rig.say('event', {'name': 'form_open'});
    t.rig.say('event', {'name': 'form_start'});
    t.rig.say('submitting');
    t.rig.say('submitted');
    t.rig.say('request_external_url', {
      'purpose': 'website_cta',
      'url': 'https://advertiser.example.invalid/',
    });
    t.rig.say('event', {'name': 'website_cta_click'});
    await pumpEventQueue();

    // Exactly the three authorized URLs, in order: no impression, no creative
    // click, no request to the advertiser's site.
    expect([
      for (final u in t.beacons) u.toString()
    ], [
      eventUrl('form_open'),
      eventUrl('form_start'),
      eventUrl('website_cta_click'),
    ]);
    expect(
        t.beacons.every((u) => u.host == 'api.tenant.example.invalid'), isTrue);
  });

  scenario("a form event's tracking query never appears in the SDK's log",
      () async {
    final t = trackedRig(failWith: http.ClientException('boom'));
    await bringToVisible(t.rig);

    t.rig.say('event', {'name': 'form_open'});
    await pumpEventQueue();

    expect(t.beacons, hasLength(1), reason: 'the beacon was attempted');
    final log = t.logs.map((l) => l.message).join('\n') +
        t.rig.logs.join('\n') +
        t.rig.controller.toString();
    expect(log, isNotEmpty);
    expect(log, isNot(contains('REDACTED_TRACKING_ONLY')));
    expect(log, isNot(contains('?t=')));
    expect(log, isNot(contains('api.tenant.example.invalid')));
  });

  // --- behaviour beyond the scenarios -----------------------------------------

  test('a listener that opens the form on Prepared causes one activation',
      () async {
    final r = rig();
    await r.controller.prepare();
    await r.controller.open();
    r.controller.state.addListener(() {
      if (r.state is LeadFormPrepared) unawaited(r.controller.open());
    });

    r.say('bridge_ready');
    r.say('prepared');

    expect(r.state, isA<LeadFormActivating>());
    expect(r.sent.where((t) => t == 'activate'), hasLength(1));
  });

  group('hostile or broken pages', () {
    test('messages the contract refuses are dropped and logged by reason only',
        () async {
      final r = await prepared();
      final before = r.state;
      final secret = 'SECRET-${DateTime.now().microsecondsSinceEpoch}';

      r.raw('not json $secret');
      r.raw(jsonEncode({'type': 'request_close', 'x': secret}));
      r.say('request_close', {'extra': secret});
      r.say('activated');
      r.say('prefill_applied');
      r.sayWith('request_close', instanceId: 'other_instance_0000000000000000');
      r.sayWith('request_close', channel: 'x' * 32);

      expect(r.state, before);
      expect(r.host.closes, isEmpty);
      expect(r.logs, isNotEmpty);
      expect(r.logs.join('\n'), isNot(contains(secret)));
      expect(r.logs.every((l) => l.startsWith('Lead form message refused: ')),
          isTrue);
    });

    test('a message from another surface is ignored', () async {
      final r = await prepared();
      r.surface
          .emit(SurfaceEvent('lead_form_9999', SurfaceEventKind.renderGone));
      expect(r.state, isA<LeadFormPrepared>());
    });

    test('a second ready before activation sends initialize again', () async {
      final r = await prepared();
      await r.controller.open();
      expect(r.state, isA<LeadFormActivating>());

      r.say('bridge_ready');

      expect(r.state, isA<LeadFormPreparing>());
      expect(r.sent, ['initialize', 'activate', 'initialize']);
      r.say('prepared');
      expect(r.state, isA<LeadFormActivating>(), reason: 'the open is kept');
      expect(r.sent.last, 'activate');
    });

    test('events are accepted and ignored', () async {
      final r = await visible();
      r.say('event');
      expect(r.state, isA<LeadFormVisible>());
    });

    scenario('a form whose web content stopped before it opened can be retried',
        () async {
      final r = await prepared();

      r.surface.emit(SurfaceEvent(
          leadFormSurfaceId(r.controller), SurfaceEventKind.renderGone));

      expect(r.state, const LeadFormFailed('renderer_gone', true));
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);

      await r.controller.retry();

      expect(r.state, isA<LeadFormPreparing>());
      expect(r.surface.created, hasLength(2));
      r.say('bridge_ready');
      r.say('prepared');
      expect(r.state, isA<LeadFormPrepared>());
    });

    scenario(
        'a form whose web content stopped after it opened fails without retry',
        () async {
      final r = await visible();

      r.surface.emit(SurfaceEvent(
          leadFormSurfaceId(r.controller), SurfaceEventKind.renderGone));

      expect(r.state, const LeadFormFailed('renderer_gone', false));
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
      await r.controller.retry();
      expect(r.surface.created, hasLength(1));
      await r.controller.dispose();
      expect(r.sent.where((t) => t == 'dispose'), isEmpty,
          reason: 'the page is gone');
    });

    scenario('a failure the contract marks final is never retryable', () async {
      final r = rig();
      await r.controller.prepare();
      r.say('bridge_ready');

      r.say('prepare_failed', {'errorCode': 'unauthorized', 'retryable': true});

      expect(r.state, const LeadFormFailed('unauthorized', false));
      await r.controller.retry();
      expect(r.sent, ['initialize']);

      // A code the contract lists as retryable keeps the page's flag.
      final u = rig();
      await u.controller.prepare();
      u.say('bridge_ready');
      u.say('prepare_failed', {'errorCode': 'rate_limited', 'retryable': true});
      expect(u.state, const LeadFormFailed('rate_limited', true));
    });

    test(
        'a load failure before the form is prepared can be retried on a new view',
        () async {
      final r = rig();
      await r.controller.prepare();
      r.surface.emit(SurfaceEvent(
          leadFormSurfaceId(r.controller), SurfaceEventKind.loadFailed));
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      await r.controller.retry();

      expect(r.state, isA<LeadFormPreparing>());
      expect(r.surface.destroyed, hasLength(1));
      expect(r.surface.created, hasLength(2));
      expect(r.surface.created.last.url, r.surface.created.first.url);
      r.say('bridge_ready');
      r.say('prepared');
      expect(r.state, isA<LeadFormPrepared>());
      expect(r.sent, ['initialize']);

      // A load failure after the page was prepared is not a load failure.
      r.surface.emit(SurfaceEvent(
          leadFormSurfaceId(r.controller), SurfaceEventKind.loadFailed));
      expect(r.state, isA<LeadFormPrepared>());
    });

    test('a view that cannot be created fails closed', () async {
      LeadFormSurface.setSupportedForTesting(true);
      final r = rig();
      r.surface.failCreate = true;
      await r.controller.prepare();
      expect(r.state, const LeadFormFailed('surface_unavailable', false));
      expect(r.logs.join('\n'), isNot(contains('index.html')));
      // The device stops declaring support: no more forms it cannot open, and
      // the integrator is warned once.
      expect(LeadFormSurface.isSupportedCached, isFalse);
      expect(await LeadFormSurface.isSupported(), isFalse);
      expect(r.logs.where((l) => l.contains('off until the app restarts')),
          hasLength(1));
      final again = rig();
      again.surface.failCreate = true;
      await again.controller.prepare();
      expect(again.logs.where((l) => l.contains('off until the app restarts')),
          isEmpty);
    });

    test('a refused launch address fails that form only', () async {
      LeadFormSurface.setSupportedForTesting(true);
      final r = rig();
      r.surface
        ..failCreate = true
        ..failCreateCode = 'bad_address';
      await r.controller.prepare();
      expect(r.state, const LeadFormFailed('surface_unavailable', false));
      expect(LeadFormSurface.isSupportedCached, isTrue);
    });

    test('the visible bound pauses while the app reports the form hidden',
        () async {
      final r = await readyToShow();
      leadFormViewOnScreen(r.controller, true);
      r.timers.advance(10000);
      r.controller.setVisible(false); // the app: not on screen right now
      r.timers.advance(60000);
      expect(r.state, isA<LeadFormReadyToShow>());
      r.controller.setVisible(true);
      expect(r.state, isA<LeadFormVisible>());
    });

    test('a message that cannot be posted fails closed', () async {
      final r = rig();
      await r.controller.prepare();
      r.surface.failPost = true;
      r.say('bridge_ready');
      await Future<void>.delayed(Duration.zero);
      expect(r.state, const LeadFormFailed('bridge_error', false));
    });

    test('disposing while the view is still being created does not leak it',
        () async {
      final r = rig();
      final gate = Completer<void>();
      r.surface.createGate = gate.future;
      final preparing = r.controller.prepare();
      await Future<void>.delayed(Duration.zero);

      await r.controller.dispose();
      gate.complete();
      await preparing;
      await Future<void>.delayed(Duration.zero);

      expect(r.surface.destroyed, isNotEmpty);
      expect(r.state, isA<LeadFormDisposed>());
    });

    test('a host that throws does not break the controller', () async {
      final r = await visible();
      r.host.throwOnClose = true;
      r.say('request_close');
      expect(r.state, isA<LeadFormVisible>());
      expect(r.logs.last, isNot(contains('StateError:')));
    });
  });

  // --- the fix round: regression tests for the audit's confirmed bugs -------

  group('fix round', () {
    final shipped = BridgeContract.shipped;

    scenario(
        "the page's own retry after a retryable failure continues the form",
        () async {
      final r = await prepared();
      await r.controller.open();
      r.controller.setVisible(true);
      r.say('prepare_failed');
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      // The page's own Try again: it activates by itself.
      r.say('activated');
      expect(r.sent, contains('prefill'));
      r.say('prefill_applied');

      expect(r.state, isA<LeadFormVisible>());
    });

    scenario(
        "a tap after the deadline loads nothing and frees the form's place",
        () async {
      var now = beforeExpiry;
      final r = FakeRig(descriptor(), fixtures, now, clock: () => now);
      await r.controller.prepare();
      r.say('bridge_ready');
      r.say('prepared');
      now = afterExpiry;

      await r.controller.open();

      expect(r.state, isA<LeadFormExpired>());
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
      expect(r.sent, isNot(contains('activate')));
    });

    scenario("expiry follows the server's clock, not the device's", () async {
      final experience = descriptor();
      // The device clock is an hour past expiresAt; the server said ten minutes
      // were left when the response arrived, one minute ago.
      final deviceNow = experience.expiresAt.add(const Duration(hours: 1));
      stampLeadGenerationDeadline(experience,
          serverDate:
              experience.expiresAt.subtract(const Duration(minutes: 10)),
          deviceNow: deviceNow,
          receivedAt: Duration.zero);
      var now = deviceNow.add(const Duration(minutes: 1));
      var mono = const Duration(minutes: 1);
      final r = FakeRig(experience, fixtures, now,
          clock: () => now, monotonic: () => mono);
      await r.controller.prepare();
      r.say('bridge_ready');
      r.say('prepared');

      await r.controller.open();

      expect(r.state, isA<LeadFormActivating>());
      expect(r.sent, contains('activate'));

      // A device that slept: its monotonic clock stood still, its wall clock
      // ran on past the server's deadline. The form expires.
      final slept = descriptor();
      stampLeadGenerationDeadline(slept,
          serverDate: slept.expiresAt.subtract(const Duration(minutes: 10)),
          deviceNow: deviceNow,
          receivedAt: Duration.zero);
      final s2 = FakeRig(slept, fixtures, now,
          clock: () => now, monotonic: () => mono);
      await s2.controller.prepare();
      s2.say('bridge_ready');
      s2.say('prepared');
      now = deviceNow.add(const Duration(minutes: 11));
      mono = const Duration(minutes: 2);
      await s2.controller.open();
      expect(s2.state, isA<LeadFormExpired>());
    });

    scenario(
        'a handshake deadline counts only the time the app is in the foreground',
        () async {
      final foreground = ValueNotifier<bool>(true);
      final r =
          FakeRig(descriptor(), fixtures, beforeExpiry, foreground: foreground);
      await r.controller.prepare();
      r.timers.advance(5000);
      foreground.value = false;
      r.timers.advance(shipped.bridgeReadyTimeoutMs * 3);
      foreground.value = true;
      expect(r.state, isA<LeadFormPreparing>());
      // It resumes with the time left, it does not start over.
      r.timers.advance(shipped.bridgeReadyTimeoutMs - 5000 - 1);
      expect(r.state, isA<LeadFormPreparing>());
      r.timers.advance(1);
      expect(r.state, const LeadFormFailed('temporary_failure', true));
    });

    scenario(
        'a ready form the app never shows fails retryably and shows again on retry',
        () async {
      final r = await readyToShow();
      // Waiting off screen never fails: the bound counts on-screen time only.
      r.timers.advance(60000);
      expect(r.state, isA<LeadFormReadyToShow>());
      leadFormViewOnScreen(r.controller, true);
      r.timers.advance(20000);
      leadFormViewOnScreen(r.controller, false);
      r.timers.advance(60000);
      leadFormViewOnScreen(r.controller, true);
      r.timers.advance(9999);
      expect(r.state, isA<LeadFormReadyToShow>());
      r.timers.advance(1);
      expect(r.state, const LeadFormFailed('temporary_failure', true));
      expect(r.surface.destroyed, isEmpty);

      r.controller.setVisible(true);
      await r.controller.retry();

      expect(r.surface.created, hasLength(1));
      expect(r.state, isA<LeadFormVisible>());
    });

    scenario('a refused answer to the step in flight ends the form', () async {
      final r = await prepared();
      await r.controller.open();
      r.say('activated', {
        'requestedAttributeKeys': ['nickname']
      });
      expect(r.state, const LeadFormFailed('bridge_error', false));
    });

    test('a device clock set back during sleep cannot keep a form alive',
        () async {
      final experience = descriptor();
      final deviceNow =
          experience.expiresAt.subtract(const Duration(minutes: 1));
      stampLeadGenerationDeadline(experience,
          serverDate: deviceNow,
          deviceNow: deviceNow,
          receivedAt: Duration.zero);
      var now = deviceNow;
      var boot = Duration.zero;
      final r = FakeRig(experience, fixtures, now,
          clock: () => now, monotonic: () => boot);
      await r.controller.prepare();
      r.say('bridge_ready');
      r.say('prepared');
      // 10 s awake, the wall clock moved back 2 minutes, then 2 minutes asleep:
      // the wall clock shows less time passed; the boot clock counted it all.
      now = deviceNow.subtract(const Duration(minutes: 2));
      boot = const Duration(minutes: 2, seconds: 10);

      await r.controller.open();

      expect(r.state, isA<LeadFormExpired>());
    });

    test('the boot clock moves forward', () async {
      final a = bootClockNow();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final b = bootClockNow();
      // Readable on the test hosts (macOS and Linux).
      expect(a, isNotNull);
      expect(b! - a!, greaterThanOrEqualTo(const Duration(milliseconds: 40)));
    });

    test('without a readable boot clock the corrected device clock decides',
        () async {
      for (final receivedAt in <Duration?>[null, Duration.zero]) {
        final experience = descriptor();
        // The device clock is an hour ahead of the server.
        final deviceNow = experience.expiresAt.add(const Duration(hours: 1));
        stampLeadGenerationDeadline(experience,
            serverDate:
                experience.expiresAt.subtract(const Duration(minutes: 10)),
            deviceNow: deviceNow,
            receivedAt: receivedAt);
        var now = deviceNow;
        // The boot clock stamped (or not), then stopped answering.
        final r = FakeRig(experience, fixtures, now,
            clock: () => now, monotonic: () => null);
        await r.controller.prepare();
        r.say('bridge_ready');
        r.say('prepared');
        expect(r.state, isA<LeadFormPrepared>(), reason: '$receivedAt');
        now = deviceNow.add(const Duration(minutes: 11));
        await r.controller.open();
        expect(r.state, isA<LeadFormExpired>(), reason: '$receivedAt');
      }
    });

    test('a listener that expires a preparing form gets no view for it',
        () async {
      var now = beforeExpiry;
      final r = FakeRig(descriptor(), fixtures, now, clock: () => now);
      r.controller.state.addListener(() {
        if (r.state is LeadFormPreparing) {
          now = afterExpiry;
          unawaited(r.controller.open());
        }
      });

      await r.controller.prepare();

      expect(r.state, isA<LeadFormExpired>());
      expect(r.surface.created, isEmpty);
    });

    test('a late answer for a replaced view changes nothing', () async {
      final r = rig();
      final gate = Completer<void>();
      r.surface.createGate = gate.future;
      unawaited(r.controller.prepare());
      await Future<void>.delayed(Duration.zero);
      r.timers.advance(shipped.bridgeReadyTimeoutMs);
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      r.surface.createGate = null;
      await r.controller.retry();
      expect(r.state, isA<LeadFormPreparing>());

      // The first create answers now, with an error.
      r.surface.failCreate = true;
      gate.complete();
      await Future<void>.delayed(Duration.zero);

      expect(r.state, isA<LeadFormPreparing>());
      r.say('bridge_ready');
      r.say('prepared');
      expect(r.state, isA<LeadFormPrepared>());
    });

    test('a load failure before ready frees the view', () async {
      final r = rig();
      await r.controller.prepare();
      r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
          SurfaceEventKind.loadFailed, null, const LoadFailure.http(503)));
      expect(r.state, const LeadFormFailed('temporary_failure', true));
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
    });

    scenario(
        'a website click is reported only when the link was handed to the app',
        () async {
      final r = await visible();

      r.say('request_external_url', {
        'purpose': 'website_cta',
        'url': 'https://advertiser.example.invalid/',
      });
      r.say('event', {'name': 'website_cta_click'});

      expect(r.host.links, isEmpty);
      expect(r.fired, isEmpty);

      // After a submission in this session the link is handed and counted.
      r.say('submitting');
      r.say('submitted');
      r.say('request_external_url', {
        'purpose': 'website_cta',
        'url': 'https://advertiser.example.invalid/',
      });
      r.say('event', {'name': 'website_cta_click'});
      expect(r.host.links.single.$2, LeadFormLinkPurpose.websiteCta);
      expect(r.fired.single, contains('WEBSITE_CTA_CLICK'));
    });

    scenario(
        'a website click the page reports before the link is counted when the link reaches the app',
        () async {
      final r = await visible();
      r.say('submitting');
      r.say('submitted');

      r.say('event', {'name': 'website_cta_click'});
      expect(r.fired, isEmpty, reason: 'held until the link is handed');

      r.say('request_external_url', {
        'purpose': 'website_cta',
        'url': 'https://advertiser.example.invalid/',
      });
      expect(r.host.links.single.$2, LeadFormLinkPurpose.websiteCta);
      expect(r.fired.single, contains('WEBSITE_CTA_CLICK'));

      // The page repeating the click counts nothing more.
      r.say('event', {'name': 'website_cta_click'});
      expect(r.fired, hasLength(1));
    });

    scenario(
        'a page that misses a handshake deadline fails with a retryable error',
        () async {
      final pack = jsonDecode(
              File('$dir/bridge/handshake-deadlines.json').readAsStringSync())
          as Map<String, dynamic>;
      final outcome = pack['outcome'] as Map<String, dynamic>;
      final limits = {
        'bridgeReadyTimeoutMs': shipped.bridgeReadyTimeoutMs,
        'preparedTimeoutMs': shipped.preparedTimeoutMs,
        'activatedTimeoutMs': shipped.activatedTimeoutMs,
        'prefillAppliedTimeoutMs': shipped.prefillAppliedTimeoutMs,
      };
      final steps = <String, Future<FakeRig> Function()>{
        'bridgeReadyTimeoutMs': () async {
          final r = rig();
          await r.controller.prepare();
          return r;
        },
        'preparedTimeoutMs': () async {
          final r = rig();
          await r.controller.prepare();
          r.say('bridge_ready');
          return r;
        },
        'activatedTimeoutMs': () async {
          final r = await prepared();
          await r.controller.open();
          return r;
        },
        'prefillAppliedTimeoutMs': () async {
          final r = await prepared();
          await r.controller.open();
          r.say('activated');
          expect(r.sent, contains('prefill'));
          return r;
        },
      };
      final deadlines = pack['deadlines'] as List;
      expect(
          deadlines.map((d) => (d as Map)['key']).toSet(), steps.keys.toSet());
      for (final d in deadlines.cast<Map<String, dynamic>>()) {
        final key = d['key'] as String;
        final ms = limits[key]!;
        final r = await steps[key]!();
        final before = r.state;

        r.timers.advance(ms - 1);
        expect(r.state, before, reason: '$key: not yet');
        r.timers.advance(1);

        expect(
            r.state,
            LeadFormFailed(
                outcome['errorCode'] as String, outcome['retryable'] as bool),
            reason: key);
        expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)],
            reason: key);
      }
      expect(outcome['retry'], 'reload');
      expect(shipped.handshakeTimeoutErrorCode, outcome['errorCode']);
    });

    scenario(
        "a retry after a missed deadline loads the form again and keeps the viewer's open",
        () async {
      final r = await prepared();
      await r.controller.open();
      r.timers.advance(shipped.activatedTimeoutMs);
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      await r.controller.retry();

      expect(r.surface.created, hasLength(2));
      expect(r.state, isA<LeadFormPreparing>());
      r.say('bridge_ready');
      r.say('prepared');
      expect(r.state, isA<LeadFormActivating>());
    });

    scenario("a page whose bridge_ready is refused fails without retry",
        () async {
      final r = rig();
      await r.controller.prepare();

      r.say('bridge_ready', {'bridgeVersion': '2'});

      expect(r.state, const LeadFormFailed('bridge_error', false));
      expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);
      r.timers.advance(shipped.bridgeReadyTimeoutMs * 10);
      expect(r.state, const LeadFormFailed('bridge_error', false));
    });

    scenario('a tap after a retryable failure retries and opens the form',
        () async {
      final r = rig();
      await r.controller.prepare();
      r.say('bridge_ready');
      r.say('prepare_failed');
      expect(r.state, const LeadFormFailed('temporary_failure', true));

      await r.controller.open();

      expect(r.sent.last, 'retry_prepare');
      expect(r.state, isA<LeadFormPreparing>());
      r.say('prepared');
      expect(r.state, isA<LeadFormActivating>());
    });

    scenario(
        'a form whose web content stopped while activating opens after a retry',
        () async {
      final r = await prepared();
      await r.controller.open();
      expect(r.state, isA<LeadFormActivating>());

      r.surface.emit(SurfaceEvent(
          leadFormSurfaceId(r.controller), SurfaceEventKind.renderGone));
      expect(r.state, const LeadFormFailed('renderer_gone', true));
      await r.controller.retry();
      r.say('bridge_ready');
      r.say('prepared');

      expect(r.state, isA<LeadFormActivating>());
    });

    scenario('a navigation away before the form is ready fails without retry',
        () async {
      final r = rig();
      await r.controller.prepare();

      r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
          SurfaceEventKind.loadFailed, null, const LoadFailure.blocked()));

      expect(r.state, const LeadFormFailed('navigation_blocked', false));
    });

    scenario('a controller that cannot be built is never handed out', () async {
      AdMoai.secureSurfaceAvailableForTesting = () => true;
      final s = sdk();
      s.leadFormSurfaceFactoryForTesting = FakeSurface.new;
      // Decoding refuses an off-contract instance id...
      expect(
          creativeWith({...descriptorJson, 'formInstanceId': 'abc'})
              .interactiveExperience,
          isA<UnsupportedInteractiveExperience>());
      // ...and a hand-built one is refused by the factory, never thrown.
      final good = descriptor();
      final bad = Creative(
        contents: const [],
        advertiser: Advertiser.fromJson(const {}),
        tracking: Tracking.fromJson(const {}),
        interactiveExperience: LeadGenerationExperience(
          formId: good.formId,
          preparedVersionId: good.preparedVersionId,
          formInstanceId: 'abc',
          launchUrl: Uri.parse('https://forms.example.invalid/form'),
          preparationToken: 'token',
          expiresAt: good.expiresAt,
        ),
      );

      expect(
          s.createLeadFormController(bad,
              presentation: LeadFormPresentation.inline, host: FakeHost()),
          isNull);
    });

    scenario('a form event beacon is tried three times', () async {
      final waits = <Duration>[];
      var calls = 0;
      var gaveUp = 0;
      await deliverFormEventBeacon(() async {
        calls++;
        return 503;
      }, onGiveUp: () => gaveUp++, wait: (d) async => waits.add(d));
      expect(calls, 3);
      expect(waits, [const Duration(seconds: 1), const Duration(seconds: 2)]);
      expect(gaveUp, 1);

      calls = 0;
      await deliverFormEventBeacon(() async {
        calls++;
        if (calls == 1) throw const SocketException('down');
        return 302;
      }, onGiveUp: () => gaveUp++, wait: (_) async {});
      expect(calls, 2);

      calls = 0;
      await deliverFormEventBeacon(() async {
        calls++;
        return 404;
      }, onGiveUp: () => gaveUp++, wait: (_) async {});
      expect(calls, 1);
      expect(gaveUp, 1);
    });
  });

  // --- surveys (Preference Collector) on the same controller ----------------

  final surveyFixtures = surveyBridgeFixtures();
  final surveyJson = surveyDescriptorJson();
  const step1 = 'form_stage_01KG000000000000000000S001';
  const step2 = 'form_stage_01KG000000000000000000S002';
  FormExperience surveyForm() => FormExperience.tryFromJson(surveyJson)!;

  FakeRig surveyRig({DateTime? now, DateTime Function()? clock}) =>
      FakeRig(surveyForm(), surveyFixtures, now ?? beforeExpiry, clock: clock);

  Future<FakeRig> surveyPrepared() async {
    final r = surveyRig();
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    return r;
  }

  Future<FakeRig> surveyVisible() async {
    final r = await surveyPrepared();
    await r.controller.open();
    r.say('activated');
    r.controller.setVisible(true);
    expect(r.state, isA<LeadFormVisible>());
    return r;
  }

  String stepUrl(FakeRig r) =>
      (surveyFixtures['step_event']!['payload'] as Map)['url'] as String;

  scenario(
      'a survey is ready to show once it is activated, with no prefill exchanged',
      () async {
    final r = await surveyPrepared();
    await r.controller.open();
    r.say('activated');
    expect(r.state, isA<LeadFormReadyToShow>());
    expect(r.sent, isNot(contains('prefill')));
    r.controller.setVisible(true);
    expect(r.sent.last, 'became_visible');
  });

  scenario('a page that runs another kind of form is never shown', () async {
    final survey = await surveyPrepared();
    await survey.controller.open();
    survey.say('activated', {'formType': 'lead_generation'});
    expect(survey.state, const LeadFormFailed('bridge_error', false));

    final lead = await prepared();
    await lead.controller.open();
    lead.say('activated', {'formType': 'preference_collector'});
    expect(lead.state, const LeadFormFailed('bridge_error', false));
  });

  scenario('a survey completes with its response id as the receipt', () async {
    final r = await surveyVisible();
    r.say('submitting');
    r.say('submitted');
    final submitted = r.state as LeadFormSubmitted;
    expect(submitted.responseId, 'response_01KG000000000000000000R001');
    expect(submitted.leadId, submitted.responseId);
  });

  scenario(
      'a receipt of the other kind is refused and the form stays where it is',
      () async {
    final survey = await surveyVisible();
    survey.say('submitting');
    survey.sayWith('submitted', payload: {
      'leadId': 'lead_01KG000000000000000000L001',
      'submittedAt': '2026-11-12T15:04:05Z',
    });
    final lead = await visible();
    lead.say('submitting');
    lead.raw(jsonEncode({
      'type': 'submitted',
      'instanceId': fixtures['submitted']!['instanceId'],
      'channel': lead.channel,
      'payload': {
        'responseId': 'response_01KG000000000000000000R001',
        'submittedAt': '2026-11-12T15:04:05Z',
      },
    }));
    expect(survey.state, isA<LeadFormSubmitting>());
    expect(lead.state, isA<LeadFormSubmitting>());

    // The refused receipt did not answer the submission: the right one does.
    survey.say('submitted');
    lead.say('submitted');
    expect(survey.state, isA<LeadFormSubmitted>());
    expect((survey.state as LeadFormSubmitted).responseId,
        'response_01KG000000000000000000R001');
    expect(lead.state, isA<LeadFormSubmitted>());
    expect((lead.state as LeadFormSubmitted).leadId, startsWith('lead_'));
  });

  scenario(
      'each step reached is reported once with the URL its step event carried',
      () async {
    final r = await surveyVisible();
    r.say('step_event');
    // A repeated step is dropped: the first URL stays.
    r.say('step_event', {
      'stepId': step1,
      'url': 'https://api.tenant.example.invalid/v1/tracking/events?t=REPEAT',
    });
    r.say('event', {'name': 'form_stage_reach', 'stepId': step1});
    r.say('event', {'name': 'form_stage_reach', 'stepId': step1});
    expect(r.fired.where((u) => u.contains('t=REPEAT')), isEmpty);
    expect(r.state, isA<LeadFormVisible>());
    final fired = r.fired.where((u) => u.contains('FORM_STAGE_REACH'));
    expect(fired, hasLength(1));
    // The SDK adds its own timing values, never the step.
    expect(fired.single, startsWith(stepUrl(r)));
    expect(fired.single, isNot(contains(step1)));
  });

  scenario('a step the SDK has no URL for is dropped, never fatal', () async {
    final r = await surveyVisible();
    r.say('step_event');
    r.say('event', {'name': 'form_stage_reach', 'stepId': step2});
    expect(r.fired.where((u) => u.contains('FORM_STAGE_REACH')), isEmpty);
    expect(r.state, isA<LeadFormVisible>());
  });

  scenario('a new activation replaces the step URLs the page sent before',
      () async {
    final r = await surveyPrepared();
    await r.controller.open();
    r.say('activated');
    r.say('step_event', {'stepId': step1, 'url': '${stepUrl(r)}&t=OLD1'});
    leadFormViewOnScreen(r.controller, true);

    // Not shown in time: a retryable failure the page recovers from by itself.
    r.timers.advance(30000);
    expect(r.state, isA<LeadFormFailed>());
    expect((r.state as LeadFormFailed).retryable, isTrue);
    r.say('activated');
    expect(r.state, isA<LeadFormReadyToShow>());
    r.say('step_event', {'stepId': step1, 'url': '${stepUrl(r)}&t=NEW1'});

    r.controller.setVisible(true);
    expect(r.state, isA<LeadFormVisible>());
    r.say('event', {'name': 'form_stage_reach', 'stepId': step1});
    r.say('event', {'name': 'form_stage_reach', 'stepId': step1});
    expect(r.fired.where((u) => u.contains('t=NEW1')), hasLength(1));
    expect(r.fired.where((u) => u.contains('t=OLD1')), isEmpty);
  });

  scenario('a lead form ignores step messages', () async {
    final r = await visible();
    r.raw(jsonEncode({
      'type': 'step_event',
      'instanceId': fixtures['activated']!['instanceId'],
      'channel': r.channel,
      'payload': surveyFixtures['step_event']!['payload'],
    }));
    r.say('event', {'name': 'form_stage_reach', 'stepId': step1});
    expect(r.fired, isEmpty);
    expect(r.state, isA<LeadFormVisible>());
  });

  scenario('an expired survey preparation never opens', () async {
    final r = surveyRig(now: afterExpiry);
    await r.controller.open();
    expect(r.state, isA<LeadFormExpired>());
    expect(r.surface.created, isEmpty);

    var now = beforeExpiry;
    final late = surveyRig(clock: () => now);
    await late.controller.prepare();
    late.say('bridge_ready');
    late.say('prepared');
    now = afterExpiry;
    await late.controller.open();
    expect(late.state, isA<LeadFormExpired>());
    expect(late.sent, isNot(contains('activate')));
  });

  scenario(
      'a survey not opened by its deadline ends by itself and the app is told',
      () async {
    var now = beforeExpiry;
    final r = surveyRig(clock: () => now);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    final seen = <LeadFormState>[];
    r.controller.state.addListener(() => seen.add(r.state));

    // Not yet: the deadline is 15:15, it is 15:00.
    now = beforeExpiry.add(const Duration(minutes: 14));
    r.timers.advance(const Duration(minutes: 14).inMilliseconds);
    expect(r.state, isA<LeadFormPrepared>());

    now = afterExpiry;
    r.timers.advance(const Duration(minutes: 6).inMilliseconds);
    expect(r.state, isA<LeadFormExpired>());
    expect(seen.whereType<LeadFormExpired>(), hasLength(1));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);

    final sent = r.sent.length;
    await r.controller.open();
    expect(r.state, isA<LeadFormExpired>());
    expect(r.sent, hasLength(sent));

    // A Lead Generation form keeps expiring only when it is opened.
    var leadNow = beforeExpiry;
    final lead =
        FakeRig(descriptor(), fixtures, beforeExpiry, clock: () => leadNow);
    leadNow = afterExpiry;
    lead.timers.advance(const Duration(minutes: 20).inMilliseconds);
    expect(lead.state, isA<LeadFormIdle>());
  });

  scenario(
      'a survey deadline that passes while the app is in the background ends it on return',
      () async {
    var now = beforeExpiry;
    final foreground = ValueNotifier<bool>(true);
    final r = FakeRig(surveyForm(), surveyFixtures, beforeExpiry,
        clock: () => now, foreground: foreground);
    foreground.value = false;
    // Real time passes; no timer ran while the app was suspended.
    now = afterExpiry;
    expect(r.state, isA<LeadFormIdle>());

    foreground.value = true;
    expect(r.state, isA<LeadFormExpired>());
  });

  scenario(
      'a survey whose activation was undone at its deadline still ends by itself',
      () async {
    var now = beforeExpiry;
    final r = surveyRig(clock: () => now);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    // One second before the deadline the viewer taps: activation is on the wire.
    r.timers.advance(const Duration(minutes: 15).inMilliseconds - 1000);
    now = afterExpiry.subtract(const Duration(minutes: 5, seconds: 1));
    await r.controller.open();
    expect(r.sent, contains('activate'));
    // The deadline passes while activating: the survey's own timer stands aside.
    now = afterExpiry;
    r.timers.advance(1000);
    expect(r.state, isA<LeadFormActivating>());

    // The page reloads before `activated`: the activation is undone, and the
    // survey's deadline applies again without another tap.
    r.say('bridge_ready');
    r.timers.advance(1000);
    expect(r.state, isA<LeadFormExpired>());
  });

  scenario(
      'a survey whose activation failed at its deadline still ends by itself',
      () async {
    var now = beforeExpiry;
    final r = surveyRig(clock: () => now);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    r.timers.advance(const Duration(minutes: 15).inMilliseconds - 1000);
    now = afterExpiry.subtract(const Duration(minutes: 5, seconds: 1));
    await r.controller.open();
    now = afterExpiry;
    r.timers.advance(1000);
    expect(r.state, isA<LeadFormActivating>());

    r.say('prepare_failed',
        {'errorCode': 'temporary_failure', 'retryable': true});
    expect(r.state, const LeadFormFailed('temporary_failure', true));
    r.timers.advance(1000);
    expect(r.state, isA<LeadFormExpired>());
  });

  scenario(
      'a survey that ended by its deadline stops watching the app come back',
      () async {
    var now = beforeExpiry;
    final foreground = _ListenerCountingNotifier();
    final r = FakeRig(surveyForm(), surveyFixtures, beforeExpiry,
        clock: () => now, foreground: foreground);
    expect(foreground.listening, isTrue);

    now = afterExpiry;
    r.timers.advance(const Duration(minutes: 20).inMilliseconds);
    expect(r.state, isA<LeadFormExpired>());
    expect(foreground.listening, isFalse);

    foreground.value = false;
    foreground.value = true;
    expect(r.state, isA<LeadFormExpired>());
  });

  /// A survey opened (activated), then closed, under [registry].
  Future<void> openedThenClosed(LeadFormRegistry registry) async {
    final first =
        FakeRig(surveyForm(), surveyFixtures, beforeExpiry, registry: registry);
    await first.controller.prepare();
    first.say('bridge_ready');
    first.say('prepared');
    await first.controller.open();
    first.say('activated');
    first.controller.setVisible(true);
    expect(first.state, isA<LeadFormVisible>());
    await first.controller.dispose();
  }

  scenario(
      'a survey this app opened reopens after its serve deadline, and the engine decides when it ends',
      () async {
    final registry = LeadFormRegistry();
    await openedThenClosed(registry);

    final minute20 = beforeExpiry.add(const Duration(minutes: 20));
    final again =
        FakeRig(surveyForm(), surveyFixtures, minute20, registry: registry);
    // No serve-deadline timer of its own: nothing wakes it up, nothing ends it.
    expect(again.timers.pending, 0);
    again.timers.advance(const Duration(minutes: 1).inMilliseconds);
    expect(again.state, isA<LeadFormIdle>());
    expect(again.timers.pending, 0);
    await again.controller.prepare();
    expect(again.surface.created, hasLength(1));
    again.say('bridge_ready');
    again.say('prepared');
    await again.controller.open();
    expect(again.sent, contains('activate'));
    again.say('activated');
    expect(again.state, isA<LeadFormReadyToShow>());

    // The engine's clock ends a session it no longer holds: the page says so.
    final late =
        FakeRig(surveyForm(), surveyFixtures, minute20, registry: registry);
    await late.controller.prepare();
    late.say('bridge_ready');
    late.say('prepare_failed', {'errorCode': 'expired', 'retryable': false});
    expect(late.state, isA<LeadFormExpired>());
  });

  scenario('a survey never opened still ends at its serve deadline', () async {
    final registry = LeadFormRegistry();
    final minute16 = beforeExpiry.add(const Duration(minutes: 16));
    final r =
        FakeRig(surveyForm(), surveyFixtures, minute16, registry: registry);
    await r.controller.prepare();
    expect(r.state, isA<LeadFormExpired>());
    expect(r.surface.created, isEmpty);
  });

  scenario('a change of signed-in user forgets which surveys were opened',
      () async {
    final registry = LeadFormRegistry();
    await openedThenClosed(registry);
    registry.disposeAll();

    final r =
        FakeRig(surveyForm(), surveyFixtures, afterExpiry, registry: registry);
    await r.controller.prepare();
    expect(r.state, isA<LeadFormExpired>());
    expect(r.surface.created, isEmpty);
  });

  scenario(
      'a survey closed for another user while its activation recovers is not remembered as opened',
      () async {
    final registry = LeadFormRegistry();
    final r =
        FakeRig(surveyForm(), surveyFixtures, beforeExpiry, registry: registry);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    expect(r.sent, contains('activate'));
    // The page fails the activation retryably, then recovers by itself.
    r.say('prepare_failed',
        {'errorCode': 'temporary_failure', 'retryable': true});
    expect(r.state, isA<LeadFormFailed>());
    // The app reacts to the recovery by closing every form for another user.
    r.controller.state.addListener(() {
      if (r.state is LeadFormActivating) registry.disposeAll();
    });
    r.say('activated');
    expect(registry.wasSurveyOpened(r.controller.formInstanceId), isFalse);
  });

  scenario('an app that withdraws surveys forgets which were opened', () async {
    final registry = LeadFormRegistry();
    await openedThenClosed(registry);
    registry.forgetOpenedSurveys();

    final r =
        FakeRig(surveyForm(), surveyFixtures, afterExpiry, registry: registry);
    await r.controller.prepare();
    expect(r.state, isA<LeadFormExpired>());
    expect(r.surface.created, isEmpty);
  });

  scenario(
      'a Lead Generation form opened before still ends at its serve deadline',
      () async {
    final registry = LeadFormRegistry();
    final first =
        FakeRig(descriptor(), fixtures, beforeExpiry, registry: registry);
    await first.controller.prepare();
    first.say('bridge_ready');
    first.say('prepared');
    await first.controller.open();
    first.say('activated');
    await first.controller.dispose();

    final again =
        FakeRig(descriptor(), fixtures, afterExpiry, registry: registry);
    await again.controller.open();
    expect(again.state, isA<LeadFormExpired>());
    expect(again.surface.created, isEmpty);
  });

  scenario(
      'a survey offline before it opens can be retried in the same session',
      () async {
    final r = surveyRig();
    await r.controller.prepare();
    r.surface.emit(SurfaceEvent(leadFormSurfaceId(r.controller),
        SurfaceEventKind.loadFailed, null, const LoadFailure.network()));
    expect(r.state, const LeadFormFailed('temporary_failure', true));

    await r.controller.retry();
    expect(r.state, isA<LeadFormPreparing>());
    expect(r.surface.created, hasLength(2));
    expect(r.controller.formInstanceId, surveyJson['formInstanceId']);
  });

  scenario(
      'a survey whose submission answer was lost can submit again in the same view',
      () async {
    final r = await surveyVisible();
    r.say('submitting');
    r.say('submit_failed');
    expect(r.state, isA<LeadFormVisible>());
    r.say('submitting');
    r.say('submitted');
    expect(r.state, isA<LeadFormSubmitted>());
    expect(r.surface.created, hasLength(1));
    expect(r.surface.destroyed, isEmpty);
  });

  scenario('a survey hidden and shown again counts no second open', () async {
    final r = await surveyVisible();
    r.say('event', {'name': 'form_open'});
    r.controller.setVisible(false);
    r.controller.setVisible(true);
    r.say('event', {'name': 'form_open'});
    expect(r.fired.where((u) => u.contains('FORM_OPEN')), hasLength(1));
  });

  scenario(
      'a survey whose web content stopped after it opened keeps nothing on the device',
      () async {
    final r = await surveyVisible();
    r.surface.emit(SurfaceEvent(
        leadFormSurfaceId(r.controller), SurfaceEventKind.renderGone));
    expect(r.state, const LeadFormFailed('renderer_gone', false));
    expect(r.surface.destroyed, [leadFormSurfaceId(r.controller)]);

    AdMoai.secureSurfaceAvailableForTesting = () => true;
    final s = sdk(optedIn: false)
      ..enablePreferenceCollector()
      ..leadFormSurfaceFactoryForTesting = FakeSurface.new;
    final again = s.createFormController(creativeWith(surveyJson),
        presentation: LeadFormPresentation.inline, host: FakeHost());
    expect(again!.formInstanceId, surveyJson['formInstanceId']);
    expect(again.state.value, isA<LeadFormIdle>());
  });
}

/// A foreground signal that tells whether anything still listens to it.
class _ListenerCountingNotifier extends ValueNotifier<bool> {
  _ListenerCountingNotifier() : super(true);

  bool get listening => hasListeners;
}
