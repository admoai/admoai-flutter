import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';

/// The scenarios of `lib/src/models/save_to_wallet.feature`, one test each.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final scenarios = <String>{};
  void scenario(String title, Future<void> Function() body) {
    scenarios.add(title);
    test(title, body);
  }

  const link =
      'https://acme.api.admoai.com/v1/wallet/save#t=ws1.eyJhIjoxfQ.c2ln_-X';

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('flutter_timezone'), (_) async => 'UTC');
  });
  tearDown(() => AdMoai.secureSurfaceAvailableForTesting = null);

  ({AdMoai sdk, List<http.Request> sent, List<LogRecord> logs}) build({
    bool wallet = true,
    bool leadForms = false,
    bool surveys = false,
    bool surface = true,
    String? apiVersion = '2025-11-01',
  }) {
    AdMoai.secureSurfaceAvailableForTesting = () => surface;
    final sent = <http.Request>[];
    final logs = <LogRecord>[];
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
        baseUrl: 'https://mock.api.admoai.com',
        apiVersion: apiVersion,
        logger: Logger.detached('wallet')
          ..level = Level.ALL
          ..onRecord.listen(logs.add),
      ),
      httpClient: MockClient((r) async {
        sent.add(r);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'placement': 'home',
                'creatives': [
                  {
                    'contents': [
                      {'key': 'destination_url', 'value': link, 'type': 'url'},
                    ],
                    'advertiser': <String, dynamic>{},
                    'tracking': <String, dynamic>{},
                    'template': {'key': 'save_to_wallet', 'style': 'default'},
                  },
                ],
              },
            ],
          }),
          200,
        );
      }),
    );
    if (wallet) sdk.enableSaveToWallet();
    if (leadForms) sdk.enableInteractiveExperiences(_Provider());
    if (surveys) sdk.enablePreferenceCollector();
    return (sdk: sdk, sent: sent, logs: logs);
  }

  Future<List<Creative>> ask(AdMoai sdk) async {
    final request =
        (sdk.createRequestBuilder()..addPlacement(key: 'home')).build();
    final response = await sdk.requestAds(request);
    return response.body.data!.first.creatives!;
  }

  Object? declared(http.Request sent) =>
      (jsonDecode(sent.body) as Map<String, dynamic>)['interactiveExperience'];

  Map<String, Object> listing(List<String> types, {List<String>? keys}) => {
        'supported': true,
        'availableAttributeKeys': keys ?? <String>[],
        'supportedTypes': types,
      };

  test('every scenario has a test', () {
    final titles = File('lib/src/models/save_to_wallet.feature')
        .readAsLinesSync()
        .map((l) => l.trim())
        .where((l) => l.startsWith('Scenario:'))
        .map((l) => l.substring('Scenario:'.length).trim())
        .toSet();
    expect(titles, isNotEmpty);
    expect(titles, equals(scenarios));
  });

  scenario('Upgrading alone declares nothing', () async {
    final t = build(wallet: false);
    await ask(t.sdk);
    expect(declared(t.sent.single), isNull);
    expect(t.sdk.saveToWalletEnabled, isFalse);
  });

  scenario(
      'An app that declared only Save to Wallet lists it alone and offers no keys',
      () async {
    final t = build();
    await ask(t.sdk);
    expect(declared(t.sent.single), listing(['save_to_wallet']));
    expect(t.sdk.saveToWalletEnabled, isTrue);
    expect(t.sdk.interactiveExperiencesEnabled, isFalse);
    expect(t.sdk.preferenceCollectorEnabled, isFalse);
  });

  scenario('A device without a secure form view still declares Save to Wallet',
      () async {
    final t = build(leadForms: true, surveys: true, surface: false);
    await ask(t.sdk);
    expect(declared(t.sent.single), listing(['save_to_wallet']));
    expect(t.sdk.saveToWalletEnabled, isTrue);
  });

  scenario('An app that also shows lead forms keeps receiving them', () async {
    final t = build(leadForms: true);
    await ask(t.sdk);
    expect(declared(t.sent.single),
        listing(['lead_generation', 'save_to_wallet'], keys: ['email']));
  });

  scenario('An app that declared everything lists everything', () async {
    final t = build(leadForms: true, surveys: true);
    await ask(t.sdk);
    expect(
        declared(t.sent.single),
        listing(['lead_generation', 'preference_collector', 'save_to_wallet'],
            keys: ['email']));
  });

  scenario('Withdrawing the declaration returns to the lead-form request',
      () async {
    final t = build(leadForms: true);
    t.sdk.disableSaveToWallet();
    await ask(t.sdk);
    expect(declared(t.sent.single), {
      'supported': true,
      'availableAttributeKeys': ['email'],
    });
    expect(t.sdk.saveToWalletEnabled, isFalse);
  });

  scenario('An app on an older API version is told these ads need 2025-11-01',
      () async {
    for (final version in [null, '2025-01-01']) {
      final t = build(apiVersion: version);
      await ask(t.sdk);
      await ask(t.sdk);
      final warnings = t.logs
          .where((r) => r.level == Level.WARNING)
          .map((r) => r.message)
          .where((m) => m.contains('2025-11-01'));
      expect(warnings, [startsWith('Save to Wallet ads are served on')]);
    }
  });

  scenario('The link of the ad reaches the app whole', () async {
    final creative = (await ask(build().sdk)).single;
    final read = creative.contents.getContent('destination_url')?.value;
    expect(read, link);
    expect(Uri.parse(read as String).toString(), link);
    expect(creative.formExperience, isNull);
    expect(creative.interactiveExperience, isNull);
  });
}

class _Provider implements LeadFormValueProvider {
  @override
  Set<StandardAttributeKey> get availableKeys => {StandardAttributeKey.email};

  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
          Set<StandardAttributeKey> keys) async =>
      const {};
}
