import 'dart:convert';
import 'dart:io';

import 'package:admoai/admoai.dart';
import 'package:admoai/src/models/interactive_experience.dart'
    show leadGenerationLaunch;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'e2e/journey_e2e_harness.dart';
import 'e2e/manifest_runner.dart';

/// Offline proof that the live runner sends `request.interactiveExperience` through the SDK's
/// opt-in. The three requests are copied verbatim from scenarios IE1, IE2 and IE3 of the published
/// @admoai/sdk-scenarios 4.0.0 (schemaVersion 7). No network: the HTTP client is a mock.
void main() {
  const ie1 = {
    'apiVersion': '2025-11-01',
    'placements': [
      {'key': 'home'}
    ],
    'interactiveExperience': {
      'supported': true,
      'availableAttributeKeys': ['fullName', 'email', 'phone'],
    },
  };
  const ie2 = {
    'apiVersion': '2025-01-01',
    'placements': [
      {'key': 'home'}
    ],
    'interactiveExperience': {
      'supported': true,
      'availableAttributeKeys': ['fullName', 'email', 'phone'],
    },
  };
  const ie3 = {
    'apiVersion': '2025-11-01',
    'placements': [
      {'key': 'home'}
    ],
    'interactiveExperience': {
      'supported': true,
      'availableAttributeKeys': <String>[],
    },
  };

  tearDown(() => AdMoai.secureSurfaceAvailableForTesting = null);

  AdMoai newSdk(String apiVersion) => AdMoai.forTesting(
        config: SDKConfig(
            baseUrl: 'https://mock.api.admoai.com', apiVersion: apiVersion),
        httpClient: MockClient((r) async => http.Response('{}', 200)),
      );

  String bodyFor(Map<String, dynamic> request) {
    final sdk = newSdk(request['apiVersion'] as String);
    applyScenarioInteractiveExperience(sdk, request['interactiveExperience']);
    final builder = sdk.createRequestBuilder();
    for (final p in (request['placements'] as List).cast<Map>()) {
      builder.addPlacement(key: p['key'] as String);
    }
    return sdk.getHttpRequest(builder.build()).body ?? '';
  }

  for (final (name, request) in [('IE1', ie1), ('IE2', ie2), ('IE3', ie3)]) {
    test('$name: the request body carries the scenario interactiveExperience',
        () {
      final entry = {'id': name, 'request': request, 'expect': {}};
      expect(validateScenarioShape(entry), isEmpty);
      final body = bodyFor(request);
      expect(
        _json(body)['interactiveExperience'],
        equals(request['interactiveExperience']),
      );
    });
  }

  test('an unknown attribute key fails with an interpreter error', () {
    final request = {
      ...ie1,
      'interactiveExperience': {
        'supported': true,
        'availableAttributeKeys': ['fullName', 'shoeSize'],
      },
    };
    expect(validateScenarioShape({'id': 'X', 'request': request, 'expect': {}}),
        isNotEmpty);
    expect(() => bodyFor(request), throwsA(isA<StateError>()));
  });

  test('another shape fails too, never silently dropped', () {
    for (final bad in [
      'yes',
      {'supported': 'yes', 'availableAttributeKeys': <String>[]},
      {'supported': true, 'availableAttributeKeys': 'email'},
    ]) {
      expect(
          () => applyScenarioInteractiveExperience(newSdk('2025-11-01'), bad),
          throwsA(isA<StateError>()));
    }
  });

  test('IE5: supported false is a valid claim and sends no opt-in', () {
    final request = {
      'apiVersion': '2025-11-01',
      'placements': [
        {'key': 'home'}
      ],
      'interactiveExperience': {
        'supported': false,
        'availableAttributeKeys': ['fullName'],
      },
    };
    expect(
        validateScenarioShape({'id': 'IE5', 'request': request, 'expect': {}}),
        isEmpty);
    expect(
        _json(bodyFor(request)).containsKey('interactiveExperience'), isFalse);
  });

  test('a request without it sends no interactiveExperience', () {
    final body = bodyFor({
      'apiVersion': '2025-11-01',
      'placements': [
        {'key': 'home'}
      ],
    });
    expect(_json(body).containsKey('interactiveExperience'), isFalse);
  });

  test('schemaVersion 6 to 14 is accepted and 15 refused', () {
    for (final v in [6, 7, 8, 9, 10, 11, 12, 13, 14]) {
      expect(() => requireSupportedSchemaVersion(v), returnsNormally);
    }
    expect(() => requireSupportedSchemaVersion(5), throwsStateError);
    expect(() => requireSupportedSchemaVersion(15), throwsStateError);
    try {
      requireSupportedSchemaVersion(15);
    } on StateError catch (e) {
      expect(e.message, contains('supportedTypes'));
    }
  });

  group('request.acceptLanguage (schemaVersion 14)', () {
    test('absent sends the shared language, a code is the SDK\'s own setting',
        () {
      expect(knownRequestKeys, contains('acceptLanguage'));
      expect(scenarioLanguage('L0', {'placements': []}), 'en');
      expect(scenarioLanguage('L1', {'acceptLanguage': 'fr'}), 'fr');
      expect(scenarioLanguage('L2', {'acceptLanguage': 'pt-BR'}), 'pt-BR');

      final sdk = AdMoai.forTesting(
        config: SDKConfig(
          baseUrl: 'https://test.admoai.com',
          defaultLanguage: scenarioLanguage('L1', {'acceptLanguage': 'fr'}),
        ),
      );
      final builder = sdk.createRequestBuilder()..addPlacement(key: 'home');
      expect(sdk.getHttpRequest(builder.build()).headers!['Accept-Language'],
          'fr');
    });

    test('no language, or a value that is not a language code, is refused', () {
      // "omit" (send no language) has no single outcome across the SDKs: iOS
      // sends the system's.
      expect(
          () => scenarioLanguage('L3', {'acceptLanguage': 'omit'}),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('cannot send a request with no language'))));
      // An explicit null is not an absent key: it is refused, never read as
      // the shared language.
      for (final bad in <Object?>[
        null,
        '',
        3,
        ['fr'],
        'fr, en;q=0.5'
      ]) {
        expect(
            () => scenarioLanguage('L4', {'acceptLanguage': bad}),
            throwsA(isA<StateError>().having((e) => e.message, 'message',
                contains('L4: request.acceptLanguage'))));
      }
    });
  });

  group('request.interactiveExperience.supportedTypes (schemaVersion 10)', () {
    Map<String, dynamic> scenario(String id) =>
        (loadManifest()['scenarios'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((s) => s['id'] == id);

    Map<String, dynamic> wireFor(String id) {
      final request = scenario(id)['request'] as Map<String, dynamic>;
      expect(validateScenarioShape(scenario(id)), isEmpty);
      return _json(bodyFor(request))['interactiveExperience']
          as Map<String, dynamic>;
    }

    test('IE8: surveys alone are declared through the survey opt-in', () {
      expect(wireFor('IE8'), {
        'supported': true,
        'availableAttributeKeys': <String>[],
        'supportedTypes': ['preference_collector'],
      });
    });

    test(
      'IE11: lead forms alone send the lead-only object, as absent means',
      () {
        expect(wireFor('IE11'), {
          'supported': true,
          'availableAttributeKeys': ['fullName', 'email', 'phone'],
        });
      },
    );

    test('IE12: both types are declared, each through its own opt-in', () {
      expect(wireFor('IE12'), {
        'supported': true,
        'availableAttributeKeys': ['fullName', 'email', 'phone'],
        'supportedTypes': ['lead_generation', 'preference_collector'],
      });
    });

    test('save_to_wallet is declared through its own opt-in, with no keys', () {
      const ie = {
        'supported': true,
        'availableAttributeKeys': <String>[],
        'supportedTypes': ['save_to_wallet'],
      };
      final sent = bodyFor({...ie1, 'interactiveExperience': ie});
      expect(_json(sent)['interactiveExperience'], ie);
    });

    test('an unknown or empty type list fails with an interpreter error', () {
      for (final types in [
        <String>[],
        ['quiz'],
        'preference_collector',
      ]) {
        final ie = {
          'supported': true,
          'availableAttributeKeys': <String>[],
          'supportedTypes': types,
        };
        expect(
          () => applyScenarioInteractiveExperience(newSdk('2025-11-01'), ie),
          throwsA(isA<StateError>()),
          reason: '$types',
        );
      }
    });

    test('keys without lead forms fail with an interpreter error', () {
      expect(
        () => applyScenarioInteractiveExperience(newSdk('2025-11-01'), {
          'supported': true,
          'availableAttributeKeys': ['email'],
          'supportedTypes': ['preference_collector'],
        }),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('expect.creative.interactiveExperience shape', () {
    List<String> shape(Object? claim) => validateScenarioShape({
          'id': 'X',
          'request': ie1,
          'expect': {
            'creative': {'interactiveExperience': claim}
          },
        });

    test('accepts false and the object', () {
      expect(shape(false), isEmpty);
      expect(
          shape({
            'type': 'lead_generation',
            'prefillAttributeKeys': ['fullName', 'email'],
          }),
          isEmpty);
    });

    test('refuses an unknown key, a non-list, a missing type and true', () {
      expect(
          shape({
            'type': 'lead_generation',
            'prefillAttributeKeys': <String>[],
            'extra': 1,
          }),
          isNotEmpty);
      expect(
          shape({'type': 'lead_generation', 'prefillAttributeKeys': 'email'}),
          isNotEmpty);
      expect(shape({'prefillAttributeKeys': <String>[]}), isNotEmpty);
      expect(shape(true), isNotEmpty);
    });

    test('schemaVersion 11: the type alone is accepted', () {
      expect(shape({'type': 'lead_generation'}), isEmpty);
      expect(
          shape({'type': 'lead_generation', 'prefillAttributeKeys': 'email'}),
          isNotEmpty,
          reason: 'present but not a list is still refused');
      expect(shape({}), isNotEmpty, reason: 'the type is still required');
    });
  });

  group('assertCreative expect.creative.interactiveExperience', () {
    const claim = {
      'type': 'lead_generation',
      'prefillAttributeKeys': ['fullName', 'email'],
    };
    const ulid = '01ARZ3NDEKTSV4RRFFQ69G5FAV';

    Creative creativeWith(InteractiveExperience? ie) => Creative(
          contents: [],
          advertiser: Advertiser(name: 'A'),
          tracking: Tracking(),
          interactiveExperience: ie,
        );

    LeadGenerationExperience experience({
      String formId = 'form_$ulid',
      Uri? launchUrl,
      String token = 'token-abc',
      DateTime? expiresAt,
      List<StandardAttributeKey> keys = const [
        StandardAttributeKey.fullName,
        StandardAttributeKey.email,
      ],
    }) =>
        LeadGenerationExperience(
          formId: formId,
          preparedVersionId: 'form_version_$ulid',
          formInstanceId: 'form_instance_$ulid',
          launchUrl:
              launchUrl ?? Uri.parse('https://10.0.0.5:8080/lead/launch'),
          preparationToken: token,
          expiresAt: expiresAt ??
              DateTime.now().toUtc().add(const Duration(minutes: 5)),
          prefillAttributeKeys: keys,
        );

    void run(Object? c, InteractiveExperience? ie,
            {Object? expected = claim}) =>
        assertCreative(
            creativeWith(ie), {'interactiveExperience': expected}, []);

    test('passes on a well-formed descriptor', () {
      expect(() => run(claim, experience()), returnsNormally);
    });

    test('false passes with no descriptor and fails with one', () {
      expect(() => run(null, null, expected: false), returnsNormally);
      expect(() => run(null, experience(), expected: false), throwsStateError);
    });

    test('schemaVersion 11: the type alone asserts no prefill keys', () {
      const typeOnly = {'type': 'lead_generation'};
      expect(() => run(null, experience(keys: const []), expected: typeOnly),
          returnsNormally);
      expect(
          () => run(null, experience(), expected: typeOnly), throwsStateError,
          reason: 'a descriptor carrying prefill keys fails a type-only claim');
      expect(() => run(null, null, expected: typeOnly), throwsStateError);
      expect(
          () => run(null, experience(), expected: {
                'type': 'lead_generation',
                'prefillAttributeKeys': 'email'
              }),
          throwsStateError,
          reason: 'present but not a list is still refused');
    });

    test('a missing descriptor fails the object claim', () {
      expect(() => run(null, null), throwsStateError);
    });

    test('an unsupported experience fails naming its type', () {
      expect(
          () => run(null, const UnsupportedInteractiveExperience(type: 'poll')),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('poll'))));
    });

    test('fails on the wrong key order', () {
      expect(
          () => run(
              null,
              experience(keys: const [
                StandardAttributeKey.email,
                StandardAttributeKey.fullName,
              ])),
          throwsStateError);
    });

    test('fails on an http launchUrl', () {
      expect(
          () => run(null,
              experience(launchUrl: Uri.parse('http://127.0.0.1:8080/lead'))),
          throwsStateError);
    });

    test('fails on a launchUrl with a query or a fragment', () {
      expect(
          () => run(null,
              experience(launchUrl: Uri.parse('https://10.0.0.5/lead?x=1'))),
          throwsStateError);
      expect(
          () => run(null,
              experience(launchUrl: Uri.parse('https://10.0.0.5/lead#f'))),
          throwsStateError);
    });

    test('fails on an empty preparation token', () {
      expect(() => run(null, experience(token: '')), throwsStateError);
    });

    test('fails on a malformed formId', () {
      expect(
          () => run(null, experience(formId: 'form_nope')), throwsStateError);
    });

    test('fails on an expiry that is not after the response arrival', () {
      expect(
          () => run(
              null,
              experience(
                  expiresAt: DateTime.now()
                      .toUtc()
                      .subtract(const Duration(minutes: 1)))),
          throwsStateError);
    });

    test('expiry is judged against the given arrival time', () {
      final expiry = DateTime.utc(2030, 1, 1);
      expect(
          () => assertCreative(creativeWith(experience(expiresAt: expiry)),
              {'interactiveExperience': claim}, [],
              responseReceivedAt: DateTime.utc(2030, 1, 2)),
          throwsStateError);
      expect(
          () => assertCreative(creativeWith(experience(expiresAt: expiry)),
              {'interactiveExperience': claim}, [],
              responseReceivedAt: DateTime.utc(2029, 12, 31)),
          returnsNormally);
    });

    test('the SDK-internal launch accessor is what is asserted', () {
      final e = experience();
      expect(leadGenerationLaunch(e).launchUrl.scheme, 'https');
    });
  });

  group('assertCreative a Preference Collector claim (IE14, schemaVersion 11)',
      () {
    const ulid = '01ARZ3NDEKTSV4RRFFQ69G5FAV';
    const claim = {'type': 'preference_collector'};
    final at = DateTime.utc(2026, 12, 12, 10);

    Map<String, dynamic> descriptor({String? launchUrl}) => {
          'type': 'preference_collector',
          'formId': 'form_$ulid',
          'preparedVersionId': 'form_version_$ulid',
          'formInstanceId': 'form_instance_$ulid',
          'launchUrl': launchUrl ?? 'https://10.0.0.5:8080/runtime/index.html',
          'preparationToken': 'token-abc',
          'expiresAt': '2026-12-12T10:15:00Z',
        };

    /// The creative exactly as the SDK decodes it: both views of the same descriptor.
    Creative creativeFrom(Map<String, dynamic>? raw) => Creative(
          contents: [],
          advertiser: Advertiser(name: 'A'),
          tracking: Tracking(),
          interactiveExperience: InteractiveExperience.tryFromJson(raw),
          formExperience: FormExperience.tryFromJson(raw),
        );

    void run(Map<String, dynamic>? raw, {Object? expected = claim}) =>
        assertCreative(
            creativeFrom(raw), {'interactiveExperience': expected}, [],
            responseReceivedAt: at);

    test('passes on a well-formed survey descriptor', () {
      expect(() => run(descriptor()), returnsNormally);
      expect(
          () => run(descriptor(), expected: {
                'type': 'preference_collector',
                'prefillAttributeKeys': <String>[],
              }),
          returnsNormally,
          reason: 'an empty list says the same as no list');
    });

    test('a claim listing prefill keys cannot hold for a survey', () {
      expect(
          () => run(descriptor(), expected: {
                'type': 'preference_collector',
                'prefillAttributeKeys': ['email'],
              }),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('carries none'))));
    });

    test('a missing or lead descriptor fails the survey claim', () {
      expect(() => run(null), throwsStateError);
      expect(() => run({...descriptor(), 'type': 'lead_generation'}),
          throwsStateError);
    });

    test('an expired or query-carrying survey launch fails', () {
      expect(
          () => assertCreative(
              creativeFrom(descriptor()), {'interactiveExperience': claim}, [],
              responseReceivedAt: DateTime.utc(2026, 12, 12, 11)),
          throwsStateError);
      expect(() => run(descriptor(launchUrl: 'https://h/x?q=1')),
          throwsStateError);
    });

    test('false fails when the creative carries a survey', () {
      expect(() => run(descriptor(), expected: false), throwsStateError);
    });
  });

  group('resolveLeadGenBaseUrl', () {
    final lan = InternetAddress('192.168.1.20');
    final lo = InternetAddress('127.0.0.1');

    test('the env value wins', () {
      expect(
          resolveLeadGenBaseUrl(
              envValue: 'https://engine.example.com/',
              baseUrl: 'http://127.0.0.1:8080',
              addresses: [lan]),
          'https://engine.example.com');
    });

    test(
        'a loopback base keeps scheme and port and takes the first non-loopback IPv4',
        () {
      expect(
          resolveLeadGenBaseUrl(
              envValue: null,
              baseUrl: 'http://127.0.0.1:8080',
              addresses: [lo, lan, InternetAddress('10.0.0.9')]),
          'http://192.168.1.20:8080');
      expect(
          resolveLeadGenBaseUrl(
              envValue: '', baseUrl: 'http://localhost:8090', addresses: [lan]),
          'http://192.168.1.20:8090');
    });

    test('a loopback env value is refused, never used', () {
      for (final bad in [
        'http://127.0.0.1:8080',
        'http://localhost:8080',
        'nonsense'
      ]) {
        expect(
            () => resolveLeadGenBaseUrl(
                envValue: bad,
                baseUrl: 'http://127.0.0.1:8080',
                addresses: [lan]),
            throwsA(isA<StateError>().having(
                (e) => e.message, 'message', contains(leadGenBaseUrlEnv))),
            reason: bad);
      }
    });

    test('a non-loopback base is kept unchanged', () {
      expect(
          resolveLeadGenBaseUrl(
              envValue: null,
              baseUrl: 'https://engine.internal:8443',
              addresses: [lan]),
          'https://engine.internal:8443');
    });

    test('no non-loopback address fails naming the env var, never loopback',
        () {
      expect(
          () => resolveLeadGenBaseUrl(
              envValue: null,
              baseUrl: 'http://127.0.0.1:8080',
              addresses: [lo]),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('ADMOAI_LEAD_GEN_E2E_BASE_URL'))));
    });
  });
}

Map<String, dynamic> _json(String body) =>
    jsonDecode(body) as Map<String, dynamic>;
