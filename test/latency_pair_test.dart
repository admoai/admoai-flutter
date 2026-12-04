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
              for (final _ in recorded) [impression, click]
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
