import 'package:flutter_test/flutter_test.dart';

import 'support/latency_pair.dart';

/// Offline proof of the pure checks behind `latencyPair` (@admoai/sdk-scenarios 4.3.0). Run with
/// `flutter test test/latency_pair_test.dart`.
void main() {
  const id1 = '3f2b8c1e-9a4d-4e6b-8c7a-1d2e3f4a5b6c';
  const id2 = '0a1b2c3d-4e5f-4a6b-9c7d-8e9f0a1b2c3d';
  const impression = 'https://e.example/v1/tracking?e=TOKEN-imp';
  const click = 'https://e.example/v1/tracking?e=TOKEN-clk&k=default';
  String pair(String url, String n, String id) =>
      '$url&sdk_decision_latency_ms=$n&sdk_decision_request_id=$id';

  List<String> check(List<List<String>> recorded,
          {List<List<String>>? served}) =>
      latencyPairFailures(
        served: served ??
            [
              for (final r in recorded)
                [impression, click].take(r.length).toList()
            ],
        recorded: recorded,
      );

  test('a good pair on every beacon of two responses passes', () {
    expect(
        check([
          [pair(impression, '412', id1), pair(click, '412', id1)],
          [pair(impression, '0', id2), pair(click, '0', id2)],
        ]),
        isEmpty);
  });

  test('a URL served without a query gets the pair after a question mark', () {
    expect(
        latencyPairFailures(served: [
          ['https://e.example/v1/tracking']
        ], recorded: [
          [
            'https://e.example/v1/tracking?sdk_decision_latency_ms=5&sdk_decision_request_id=$id1'
          ]
        ]),
        isEmpty);
  });

  test('a missing key fails', () {
    expect(
        check([
          ['$impression&sdk_decision_latency_ms=3'],
        ]),
        isNotEmpty);
    expect(
        check([
          [impression]
        ]),
        isNotEmpty);
  });

  test('a repeated key fails', () {
    expect(
        check([
          ['${pair(impression, '3', id1)}&sdk_decision_latency_ms=3'],
        ]),
        isNotEmpty);
    expect(
        check([
          [
            'https://e.example/v1/tracking?e=TOKEN-imp&sdk_decision_latency_ms=3&sdk_decision_latency_ms=3&sdk_decision_request_id=$id1'
          ],
        ], served: [
          [
            'https://e.example/v1/tracking?e=TOKEN-imp&sdk_decision_latency_ms=3'
          ]
        ]),
        isNotEmpty);
  });

  test('a negative or non-integer latency fails', () {
    for (final n in ['-1', '1.5', '01', 'abc', '']) {
      expect(
          check([
            [pair(impression, n, id1)]
          ]),
          isNotEmpty,
          reason: n);
    }
  });

  test('an uppercase id or one that is not a v4 UUID fails', () {
    expect(
        check([
          [pair(impression, '3', id1.toUpperCase())]
        ]),
        isNotEmpty);
    expect(
        check([
          [pair(impression, '3', '3f2b8c1e-9a4d-1e6b-8c7a-1d2e3f4a5b6c')]
        ]),
        isNotEmpty);
  });

  test('a tampered token fails', () {
    expect(
        check([
          [pair('https://e.example/v1/tracking?e=TOKEN-imq', '3', id1)]
        ]),
        isNotEmpty);
  });

  test('a pair that differs within a response fails', () {
    expect(
        check([
          [pair(impression, '3', id1), pair(click, '4', id1)]
        ]),
        isNotEmpty);
    expect(
        check([
          [pair(impression, '3', id1), pair(click, '3', id2)]
        ]),
        isNotEmpty);
  });

  test('the same id across responses fails', () {
    expect(
        check([
          [pair(impression, '3', id1)],
          [pair(impression, '9', id1)],
        ]),
        isNotEmpty);
  });

  group('the served URL is kept byte for byte', () {
    List<String> one(String served, String recorded) => latencyPairFailures(
          served: [
            [served]
          ],
          recorded: [
            [recorded]
          ],
        );
    const p7 = 'sdk_decision_latency_ms=7&sdk_decision_request_id=$id1';

    test('a lost & in the served query fails', () {
      expect(
          one('https://t/v1/tracking?e=T&&k=d',
              'https://t/v1/tracking?e=T&k=d&$p7'),
          isNotEmpty);
    });

    test('an added & before the pair fails', () {
      expect(
          one('https://t/v1/tracking?e=abc',
              'https://t/v1/tracking?e=abc&&$p7'),
          isNotEmpty);
    });

    test('a served query ending in & takes the pair with no extra &', () {
      expect(
          one('https://t/v1/tracking?e=abc&',
              'https://t/v1/tracking?e=abc&$p7'),
          isEmpty);
    });

    test('a served #fragment stays after the pair', () {
      expect(
          one('https://t/v1/tracking?e=abc#sec',
              'https://t/v1/tracking?e=abc&$p7#sec'),
          isEmpty);
      expect(
          one('https://t/v1/tracking?e=abc#sec',
              'https://t/v1/tracking?e=abc#sec&$p7'),
          isNotEmpty);
    });

    test('a served URL without a query gets ?<pair>', () {
      expect(
          one('https://t/v1/tracking', 'https://t/v1/tracking?$p7'), isEmpty);
    });

    test('a served URL already holding a timing key is sent unchanged', () {
      const served = 'https://t/v1/tracking?e=abc&sdk_decision_latency_ms=1';
      expect(one(served, served), isNotEmpty,
          reason: 'everyBeaconCarriesPair still wants the pair');
      expect(
          latencyPairFailures(
            served: [
              [served]
            ],
            recorded: [
              [served]
            ],
            everyBeaconCarriesPair: false,
            distinctIdAcrossResponses: false,
          ),
          isEmpty);
      expect(
          latencyPairFailures(
            served: [
              [served]
            ],
            recorded: [
              ['$served&$p7']
            ],
            everyBeaconCarriesPair: false,
            distinctIdAcrossResponses: false,
          ),
          isNotEmpty);
    });

    test('expectedSend and isServedPlusPair agree', () {
      expect(expectedSend('https://t/x?a=1#f', '3', id1),
          'https://t/x?a=1&sdk_decision_latency_ms=3&sdk_decision_request_id=$id1#f');
      expect(
          isServedPlusPair('https://t/x?a=1&$p7', 'https://t/x?a=1'), isTrue);
      expect(
          isServedPlusPair('https://t/x?a=1&&$p7', 'https://t/x?a=1'), isFalse);
      expect(isServedPlusPair('https://t/x?a=1', 'https://t/x?a=1'), isFalse);
    });

    test('an appended pair with a value the SDK never sends is refused', () {
      const plain = 'https://t/x?e=T';
      expect(
          isServedPlusPair(
              '$plain&sdk_decision_latency_ms=-1&sdk_decision_request_id=$id1',
              plain),
          isFalse);
      expect(
          isServedPlusPair(
              '$plain&sdk_decision_latency_ms=5&sdk_decision_request_id=invalid',
              plain),
          isFalse);
      expect(
          isServedPlusPair(
              '$plain&sdk_decision_latency_ms=5&sdk_decision_request_id=${id1.toUpperCase()}',
              plain),
          isFalse);
    });
  });

  test(
      'the recorded beacons equal the served ones of the beacons fired, as a multiset',
      () {
    // Served impression and click, but the impression was sent twice.
    for (final everyBeaconCarriesPair in [true, false]) {
      expect(
          latencyPairFailures(
            served: [
              [impression, click]
            ],
            recorded: [
              [pair(impression, '3', id1), pair(impression, '3', id1)]
            ],
            everyBeaconCarriesPair: everyBeaconCarriesPair,
          ),
          isNotEmpty,
          reason: 'everyBeaconCarriesPair: $everyBeaconCarriesPair');
    }
    // Order does not matter.
    expect(
        check([
          [pair(click, '3', id1), pair(impression, '3', id1)]
        ]),
        isEmpty);
  });

  test('a response without a beacon fails', () {
    expect(check([[]]), isNotEmpty);
  });

  group('latencyPair shape', () {
    Map<String, dynamic> block() => {
          'responses': 2,
          'fire': ['impression', 'click'],
          'expect': {'everyBeaconCarriesPair': true},
        };

    test('the LT1 block is executable', () {
      expect(latencyPairShapeProblems(block()), isEmpty);
    });

    test('an expect value that is not a boolean fails; false is allowed', () {
      expect(
          latencyPairShapeProblems({
            ...block(),
            'expect': {'everyBeaconCarriesPair': 'true'}
          }),
          isNotEmpty);
      expect(
          latencyPairShapeProblems({
            ...block(),
            'expect': {'everyBeaconCarriesPair': 1}
          }),
          isNotEmpty);
      expect(
          latencyPairShapeProblems({
            ...block(),
            'expect': {
              'everyBeaconCarriesPair': true,
              'samePairWithinResponse': false
            }
          }),
          isEmpty);
    });

    test('an unknown key fails, in the block, in expect and in fire', () {
      expect(latencyPairShapeProblems({...block(), 'retries': 1}), isNotEmpty);
      expect(
          latencyPairShapeProblems({
            ...block(),
            'expect': {'somethingNew': true}
          }),
          isNotEmpty);
      expect(
          latencyPairShapeProblems({
            ...block(),
            'fire': ['impression', 'expand']
          }),
          isNotEmpty);
    });
  });
}
