import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/interactive/secure_form_surface.dart'
    show LeadFormSurface;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

import 'support/lead_form_support.dart';

/// The scenarios of `lib/src/interactive/form_controller.feature`, one test per
/// scenario, named after it. `every scenario has a test` holds the binding.
/// The lead descriptor and the bridge messages are the contract pack's; the
/// survey descriptor is the same shape with type `preference_collector`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  hierarchicalLoggingEnabled = true;

  final scenarios = <String>{};
  void scenario(String title, Future<void> Function() body) {
    scenarios.add(title);
    test(title, body);
  }

  final beforeExpiry =
      DateTime.parse(leadFormDescriptorJson()['expiresAt'] as String)
          .subtract(const Duration(minutes: 5));

  Map<String, dynamic> surveyJson() => surveyDescriptorJson();
  final surveyFixtures = surveyBridgeFixtures();

  Creative creativeWith(Map<String, dynamic>? experience) => Creative.fromJson({
        'contents': [],
        'advertiser': {},
        'tracking': {},
        if (experience != null) 'interactiveExperience': experience,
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

  ({AdMoai sdk, List<LogRecord> logs}) build({
    bool leadForms = false,
    bool surveys = false,
    bool surface = true,
  }) {
    AdMoai.secureSurfaceAvailableForTesting = () => surface;
    final logs = <LogRecord>[];
    final logger =
        Logger('form-controller-${scenarios.length}-${logs.hashCode}')
          ..level = Level.ALL
          ..onRecord.listen(logs.add);
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
        baseUrl: 'https://mock.api.admoai.com',
        apiVersion: '2025-11-01',
        logger: logger,
      ),
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    )..leadFormSurfaceFactoryForTesting = FakeSurface.new;
    if (leadForms) sdk.enableInteractiveExperiences(NoPrefill());
    if (surveys) sdk.enablePreferenceCollector();
    return (sdk: sdk, logs: logs);
  }

  bool logged(List<LogRecord> logs, String reason) =>
      logs.any((r) => r.message.contains(reason));

  test('every scenario has a test', () {
    final titles = File('lib/src/interactive/form_controller.feature')
        .readAsLinesSync()
        .map((l) => l.trim())
        .where((l) => l.startsWith('Scenario:'))
        .map((l) => l.substring('Scenario:'.length).trim())
        .toSet();

    expect(titles, isNotEmpty);
    expect(titles, equals(scenarios));
  });

  scenario(
      'A survey opens through the general entry point once the app declared surveys',
      () async {
    final t = build(surveys: true);
    final controller = t.sdk.createFormController(creativeWith(surveyJson()),
        presentation: LeadFormPresentation.fullScreen, host: FakeHost());
    expect(controller, isNotNull);
    expect(controller!.presentation, LeadFormPresentation.fullScreen);
    expect(controller.formInstanceId, surveyJson()['formInstanceId']);
    expect(controller.state.value, isA<LeadFormIdle>());
  });

  scenario(
      'An app that has not declared surveys never gets a survey controller',
      () async {
    final t = build(leadForms: true);
    expect(
        t.sdk.createFormController(creativeWith(surveyJson()),
            presentation: LeadFormPresentation.inline, host: FakeHost()),
        isNull);
    expect(
        logged(
            t.logs, 'the app has not declared that it shows this kind of form'),
        isTrue);
  });

  scenario('The lead-form API never opens a survey', () async {
    final t = build(leadForms: true, surveys: true);
    expect(
        t.sdk.createLeadFormController(creativeWith(surveyJson()),
            presentation: LeadFormPresentation.inline, host: FakeHost()),
        isNull);
  });

  scenario(
      'A lead creative the app built itself opens through the general entry point',
      () async {
    final t = build(leadForms: true);
    final served = creativeWith(leadFormDescriptorJson());
    final lead = served.interactiveExperience! as LeadGenerationExperience;
    final creative = Creative(
        contents: served.contents,
        advertiser: served.advertiser,
        tracking: served.tracking,
        interactiveExperience: lead);
    expect(creative.formExperience, isNull);
    final controller = t.sdk.createFormController(creative,
        presentation: LeadFormPresentation.inline, host: FakeHost());
    expect(controller, isNotNull);
    expect(controller!.formInstanceId, lead.formInstanceId);
    expect(controller.state.value, isA<LeadFormIdle>());
  });

  scenario(
      'A lead form opens through the general entry point with the lead-form opt-in only',
      () async {
    final t = build(surveys: true);
    final creative = creativeWith(leadFormDescriptorJson());
    expect(
        t.sdk.createFormController(creative,
            presentation: LeadFormPresentation.inline, host: FakeHost()),
        isNull);
    t.sdk.enableInteractiveExperiences(NoPrefill());
    final controller = t.sdk.createFormController(creative,
        presentation: LeadFormPresentation.inline, host: FakeHost());
    expect(controller, isNotNull);
    expect(
        controller!.formInstanceId, leadFormDescriptorJson()['formInstanceId']);
    expect(controller.state.value, isA<LeadFormIdle>());
  });

  scenario('A device without a secure form view gets no form controller',
      () async {
    final t = build(surveys: true, surface: false);
    expect(
        t.sdk.createFormController(creativeWith(surveyJson()),
            presentation: LeadFormPresentation.inline, host: FakeHost()),
        isNull);
    expect(
        logged(t.logs, 'this device cannot host the secure form view'), isTrue);
  });

  scenario(
      'A creative without a usable form gets no controller and never throws',
      () async {
    final t = build(leadForms: true, surveys: true);
    for (final experience in [
      null,
      surveyJson()..['type'] = 'future_experience',
      surveyJson()..remove('launchUrl'),
    ]) {
      expect(
          t.sdk.createFormController(creativeWith(experience),
              presentation: LeadFormPresentation.inline, host: FakeHost()),
          isNull);
    }
    expect(
        t.logs
            .where((r) => r.message
                .contains('the creative has no form this SDK can open'))
            .length,
        3);
  });

  scenario('A survey asks the app for no values', () async {
    final form = FormExperience.tryFromJson(surveyJson())!;
    final r = FakeRig(form, surveyFixtures, beforeExpiry);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    expect(r.sent, isNot(contains('prefill')));
    expect(r.state, isA<LeadFormReadyToShow>());
  });

  scenario('The submitted receipt reads as a response id', () async {
    final form = FormExperience.tryFromJson(surveyJson())!;
    final r = FakeRig(form, surveyFixtures, beforeExpiry);
    await r.controller.prepare();
    r.say('bridge_ready');
    r.say('prepared');
    await r.controller.open();
    r.say('activated');
    r.controller.setVisible(true);
    expect(r.state, isA<LeadFormVisible>());
    r.say('submitting');
    r.say('submitted');
    final submitted = r.state as LeadFormSubmitted;
    expect(submitted.responseId, 'response_01KG000000000000000000R001');
    expect(submitted.responseId, submitted.leadId);
  });

  scenario(
      'Withdrawing surveys closes the open surveys and keeps the lead forms',
      () async {
    final t = build(leadForms: true, surveys: true);
    final survey = t.sdk.createFormController(creativeWith(surveyJson()),
        presentation: LeadFormPresentation.inline, host: FakeHost())!;
    final lead = t.sdk.createFormController(
        creativeWith(leadFormDescriptorJson()),
        presentation: LeadFormPresentation.inline,
        host: FakeHost())!;
    t.sdk.disablePreferenceCollector();
    expect(survey.state.value, isA<LeadFormDisposed>());
    expect(lead.state.value, isA<LeadFormIdle>());
  });

  scenario('Withdrawing lead forms keeps the open surveys', () async {
    final t = build(leadForms: true, surveys: true);
    final survey = t.sdk.createFormController(creativeWith(surveyJson()),
        presentation: LeadFormPresentation.inline, host: FakeHost())!;
    final lead = t.sdk.createLeadFormController(
        creativeWith(leadFormDescriptorJson()),
        presentation: LeadFormPresentation.inline,
        host: FakeHost())!;
    t.sdk.disableInteractiveExperiences();
    expect(lead.state.value, isA<LeadFormDisposed>());
    expect(survey.state.value, isA<LeadFormIdle>());
  });

  scenario(
      'A change of signed-in user, or closing all forms, closes surveys too',
      () async {
    for (final signOut in [
      (AdMoai sdk) => sdk.setUserConfig(id: 'user-b'),
      (AdMoai sdk) => sdk.disposeAllLeadForms(),
    ]) {
      final t = build(leadForms: true, surveys: true);
      t.sdk.setUserConfig(id: 'user-a');
      final survey = t.sdk.createFormController(creativeWith(surveyJson()),
          presentation: LeadFormPresentation.inline, host: FakeHost())!;
      final lead = t.sdk.createLeadFormController(
          creativeWith(leadFormDescriptorJson()),
          presentation: LeadFormPresentation.inline,
          host: FakeHost())!;
      signOut(t.sdk);
      expect(survey.state.value, isA<LeadFormDisposed>());
      expect(lead.state.value, isA<LeadFormDisposed>());
    }
  });
}
