import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/interactive/secure_form_surface.dart'
    show LeadFormSurface;
import 'package:admoai/src/models/form_experience.dart'
    show formExperienceLaunch;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

/// The scenarios of `lib/src/models/form_experience.feature`, one test per
/// scenario, named after it. `every scenario has a test` holds the binding.
/// The lead descriptor and the lead request shapes are the contract pack's,
/// under `test/fixtures/interactive_experience`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  hierarchicalLoggingEnabled = true;

  const dir = 'test/fixtures/interactive_experience';
  final scenarios = <String>{};

  void scenario(String title, Future<void> Function() body) {
    scenarios.add(title);
    test(title, body);
  }

  Map<String, dynamic> fixture(String name) =>
      jsonDecode(File('$dir/$name').readAsStringSync()) as Map<String, dynamic>;

  Map<String, dynamic> leadDescriptor() => Map<String, dynamic>.from(
      fixture('creative-descriptor.json')['interactiveExperience'] as Map);

  Map<String, dynamic> surveyDescriptor() {
    final d = leadDescriptor()
      ..['type'] = 'preference_collector'
      ..remove('prefillAttributeKeys');
    return d;
  }

  tearDown(() {
    AdMoai.secureSurfaceAvailableForTesting = null;
    LeadFormSurface.resetSupportForTesting();
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('flutter_timezone'), (_) async => 'UTC');
  });

  ({AdMoai sdk, List<http.Request> sent, List<LogRecord> logs}) build({
    LeadFormValueProvider? provider,
    bool surveys = false,
    bool surface = true,
    String? apiVersion = '2025-11-01',
    String responseBody = '{"success":true,"data":[]}',
  }) {
    AdMoai.secureSurfaceAvailableForTesting = () => surface;
    final sent = <http.Request>[];
    final logs = <LogRecord>[];
    final logger = Logger('form-${scenarios.length}-${sent.hashCode}')
      ..level = Level.ALL
      ..onRecord.listen(logs.add);
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
        baseUrl: 'https://mock.api.admoai.com',
        apiVersion: apiVersion,
        logger: logger,
      ),
      httpClient: MockClient((r) async {
        sent.add(r);
        return http.Response(responseBody, 200);
      }),
    );
    if (provider != null) sdk.enableInteractiveExperiences(provider);
    if (surveys) sdk.enablePreferenceCollector();
    return (sdk: sdk, sent: sent, logs: logs);
  }

  DecisionRequest request(AdMoai sdk) =>
      (sdk.createRequestBuilder()..addPlacement(key: 'ride_summary_banner'))
          .build();

  Future<Map<String, dynamic>> sentBody(
      AdMoai sdk, List<http.Request> sent) async {
    await sdk.requestAds(request(sdk));
    return jsonDecode(sent.last.body) as Map<String, dynamic>;
  }

  Map<String, dynamic> creativeJson([Map<String, dynamic>? experience]) => {
        'contents': [],
        'advertiser': {},
        'tracking': {},
        if (experience != null) 'interactiveExperience': experience,
      };

  Future<List<Creative>> decode(List<Map<String, dynamic>> creatives) async {
    final t = build(
      responseBody: jsonEncode({
        'success': true,
        'data': [
          {'placement': 'p0', 'creatives': creatives},
        ],
      }),
    );
    final res = await t.sdk.requestAds(request(t.sdk));
    return [
      for (final d in res.body.data!) ...(d.creatives ?? const <Creative>[]),
    ];
  }

  test('every scenario has a test', () {
    final titles = File('lib/src/models/form_experience.feature')
        .readAsLinesSync()
        .map((l) => l.trim())
        .where((l) => l.startsWith('Scenario:'))
        .map((l) => l.substring('Scenario:'.length).trim())
        .toSet();

    expect(titles, isNotEmpty);
    expect(titles, equals(scenarios));
  });

  scenario(
      "An upgraded app that has not declared surveys sends today's request",
      () async {
    final t = build(provider: _Provider({StandardAttributeKey.email}));
    final body = await sentBody(t.sdk, t.sent);
    expect(body['interactiveExperience'], {
      'supported': true,
      'availableAttributeKeys': ['email'],
    });
    expect(t.sdk.preferenceCollectorEnabled, isFalse);
  });

  scenario('An upgraded app with no forms at all still declares nothing',
      () async {
    final t = build();
    final body = await sentBody(t.sdk, t.sent);
    expect(body.containsKey('interactiveExperience'), isFalse);
  });

  scenario('An app that shows lead forms and surveys lists both types',
      () async {
    final t =
        build(provider: _Provider({StandardAttributeKey.email}), surveys: true);
    final body = await sentBody(t.sdk, t.sent);
    expect(body['interactiveExperience'], {
      'supported': true,
      'availableAttributeKeys': ['email'],
      'supportedTypes': ['lead_generation', 'preference_collector'],
    });
  });

  scenario(
      'An app that shows surveys only lists surveys alone and offers no keys',
      () async {
    final t = build(surveys: true);
    final body = await sentBody(t.sdk, t.sent);
    expect(body['interactiveExperience'], {
      'supported': true,
      'availableAttributeKeys': <String>[],
      'supportedTypes': ['preference_collector'],
    });
    expect(t.sdk.interactiveExperiencesEnabled, isFalse);
  });

  scenario('A device without a secure form view does not declare surveys',
      () async {
    final t = build(surveys: true, surface: false);
    final body = await sentBody(t.sdk, t.sent);
    expect(body.containsKey('interactiveExperience'), isFalse);
  });

  scenario(
      'An app that withdraws surveys stops listing them and keeps its lead forms',
      () async {
    final t =
        build(provider: _Provider({StandardAttributeKey.email}), surveys: true);
    t.sdk.disablePreferenceCollector();
    final body = await sentBody(t.sdk, t.sent);
    expect(body['interactiveExperience'], {
      'supported': true,
      'availableAttributeKeys': ['email'],
    });
    expect(t.sdk.interactiveExperiencesEnabled, isTrue);
  });

  scenario(
      'The survey declaration reads as off on a device that cannot host the form',
      () async {
    final t = build(surveys: true, surface: false);
    expect(t.sdk.preferenceCollectorEnabled, isFalse);
  });

  scenario('The app can read back whether it declared surveys', () async {
    final t = build(surveys: true);
    final before = t.sdk.preferenceCollectorEnabled;
    t.sdk.disablePreferenceCollector();
    expect(before, isTrue);
    expect(t.sdk.preferenceCollectorEnabled, isFalse);
  });

  scenario(
      'An app that declared surveys without an API version is told surveys need 2025-11-01',
      () async {
    final t = build(surveys: true, apiVersion: null);
    await t.sdk.requestAds(request(t.sdk));
    await t.sdk.requestAds(request(t.sdk));
    final warnings = t.logs
        .where((r) =>
            r.level == Level.WARNING && r.message.contains(_surveyWarning))
        .length;
    expect(warnings, 1);
  });

  scenario(
      'An app with lead forms and surveys and no API version is told about both',
      () async {
    final t =
        build(provider: _Provider(const {}), surveys: true, apiVersion: null);
    await t.sdk.requestAds(request(t.sdk));
    final warnings =
        t.logs.where((r) => r.level == Level.WARNING).map((r) => r.message);
    expect(warnings.where((m) => m.contains(_leadWarning)), hasLength(1));
    expect(warnings.where((m) => m.contains(_surveyWarning)), hasLength(1));
  });

  scenario(
      'An app that declared surveys on an older API version is told surveys need 2025-11-01',
      () async {
    final t = build(surveys: true, apiVersion: '2025-01-01');
    await t.sdk.requestAds(request(t.sdk));
    await t.sdk.requestAds(request(t.sdk));
    final warnings = t.logs
        .where((r) =>
            r.level == Level.WARNING && r.message.contains(_surveyWarning))
        .length;
    expect(warnings, 1);
  });

  scenario(
      'An app that hosts lead forms on an older API version is told lead forms need 2025-11-01',
      () async {
    final t = build(provider: _Provider(const {}), apiVersion: '2025-01-01');
    await t.sdk.requestAds(request(t.sdk));
    expect(
        t.logs.where((r) =>
            r.level == Level.WARNING && r.message.contains(_leadWarning)),
        hasLength(1));
  });

  scenario('An app on API version 2025-11-01 gets no API version warning',
      () async {
    final t = build(provider: _Provider(const {}), surveys: true);
    await t.sdk.requestAds(request(t.sdk));
    expect(
        t.logs.where((r) =>
            r.level == Level.WARNING &&
            (r.message.contains(_leadWarning) ||
                r.message.contains(_surveyWarning))),
        isEmpty);
  });

  scenario(
      'A survey creative reads as unsupported through the existing experience API',
      () async {
    final creative = (await decode([creativeJson(surveyDescriptor())])).single;
    final experience = creative.interactiveExperience;
    expect(experience, isA<UnsupportedInteractiveExperience>());
    expect(experience!.type, 'preference_collector');
  });

  scenario(
      'A survey creative carries its survey through the general form descriptor',
      () async {
    final raw = surveyDescriptor();
    final form = (await decode([creativeJson(raw)])).single.formExperience!;
    expect(form.type, same(FormExperienceType.preferenceCollector));
    expect(form.type.wireName, 'preference_collector');
    expect(form.formId, raw['formId']);
    expect(form.preparedVersionId, raw['preparedVersionId']);
    expect(form.formInstanceId, raw['formInstanceId']);
    expect(form.expiresAt, DateTime.parse(raw['expiresAt'] as String));
    expect(form.expiresAt.isUtc, isTrue);
    final launch = formExperienceLaunch(form);
    expect(launch.launchUrl.toString(), raw['launchUrl']);
    expect(launch.preparationToken, raw['preparationToken']);
    // The launch link and token never leak through the public surface.
    expect(form.toString(), isNot(contains(raw['preparationToken'] as String)));
    expect(form.toString(), isNot(contains(raw['launchUrl'] as String)));
  });

  scenario(
      'A lead form creative carries the same form through the general form descriptor',
      () async {
    final creative = (await decode([creativeJson(leadDescriptor())])).single;
    final lead = creative.interactiveExperience as LeadGenerationExperience;
    final form = creative.formExperience!;
    expect(form.type, same(FormExperienceType.leadGeneration));
    expect(form.formId, lead.formId);
    expect(form.preparedVersionId, lead.preparedVersionId);
    expect(form.formInstanceId, lead.formInstanceId);
    expect(form.expiresAt, lead.expiresAt);
  });

  scenario(
      'Unknown types and malformed survey details never break the response',
      () async {
    final unknown = surveyDescriptor()..['type'] = 'future_experience';
    final noLink = surveyDescriptor()..remove('launchUrl');
    final plainHttp = surveyDescriptor()
      ..['launchUrl'] = 'http://api.tenant.example.invalid/x';
    final creatives = await decode([
      creativeJson(unknown),
      creativeJson(noLink),
      creativeJson(plainHttp),
      creativeJson(),
    ]);
    expect(creatives, hasLength(4));
    expect(creatives.map((c) => c.formExperience), everyElement(isNull));
    expect(creatives.last.interactiveExperience, isNull);
    expect(creatives.take(3).map((c) => c.interactiveExperience),
        everyElement(isA<UnsupportedInteractiveExperience>()));
    expect(FormExperienceType.fromWire('future_experience'), isNull);
    expect(FormExperienceType.fromWire(null), isNull);
  });
}

class _Provider implements LeadFormValueProvider {
  _Provider(this._keys);

  final Set<StandardAttributeKey> _keys;

  @override
  Set<StandardAttributeKey> get availableKeys => _keys;

  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
          Set<StandardAttributeKey> keys) async =>
      const {};
}

/// The wording the Android SDK logs, word for word (Admoai.kt).
const _leadWarning =
    'Lead Generation ads are served on apiVersion "2025-11-01" '
    'only; this request declares support but will not be served one.';
const _surveyWarning =
    'Preference Collector surveys are served on apiVersion "2025-11-01" only; '
    'this request declares surveys but will not be served one.';
