import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/host_app/qa_touch_overlay.dart';

/// The host app's QA overlay (tool/host_app/qa_touch_overlay.dart): QA tooling
/// for the evidence videos, not SDK behaviour, so it has no feature file.
void main() {
  QaTouchOverlayState overlay(WidgetTester tester) =>
      tester.state<QaTouchOverlayState>(find.byType(QaTouchOverlay));

  Future<List<int>> pumpWithButton(WidgetTester tester) async {
    final taps = <int>[];
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => QaTouchOverlay(child: child!),
      home: Scaffold(
        body: Center(
          child: ElevatedButton(
            key: const Key('target'),
            onPressed: () => taps.add(1),
            child: const Text('Tap me'),
          ),
        ),
      ),
    ));
    return taps;
  }

  testWidgets('a tap is marked where it landed and still reaches the control',
      (tester) async {
    final taps = await pumpWithButton(tester);
    final center = tester.getCenter(find.byKey(const Key('target')));

    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(overlay(tester).marks.single.position, center);
    expect(overlay(tester).marks.single.endedAt, isNull);

    await gesture.up();
    await tester.pump();
    expect(taps, [1], reason: 'the overlay only watches touches');
    expect(overlay(tester).marks.single.endedAt, isNotNull);
  });

  testWidgets('a mark follows the finger while it moves', (tester) async {
    await pumpWithButton(tester);
    final gesture = await tester.startGesture(const Offset(50, 50));
    await gesture.moveTo(const Offset(80, 120));
    await tester.pump();
    expect(overlay(tester).marks.single.position, const Offset(80, 120));
    await gesture.up();
  });

  testWidgets('every touch of a sequence gets its own mark', (tester) async {
    await pumpWithButton(tester);
    await tester.tapAt(const Offset(40, 40));
    await tester.tapAt(const Offset(200, 300));
    await tester.pump();
    expect(overlay(tester).marks.map((m) => m.position),
        [const Offset(40, 40), const Offset(200, 300)]);
  });
}
