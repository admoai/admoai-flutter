import 'package:admoai/admoai.dart';
import 'package:flutter_test/flutter_test.dart';

// The `expect.creative` keys that the fixture scenarios (offline) and the live scenarios (against
// an engine) share, with the exact same semantics, so the two interpreters cannot drift: one
// implementation, two callers (test/fixture_scenarios_test.dart, test/e2e/manifest_runner.dart).

/// The `metadata` keys the manifest may name that this SDK can read.
const supportedMetadataKeys = [
  'effectiveStandardFormatKey',
  'effectiveStandardFormatVersion',
  'templateSource',
  'assetContext',
  'language',
];

/// `metadata`: for each listed key the served value equals the expected one; JSON null expects
/// the key to be absent. A key this SDK cannot read FAILS, never passes by being skipped.
void checkMetadataExpectation(String id, dynamic expected, Metadata? metadata) {
  if (expected is! Map) {
    fail('$id: metadata expectation is not an object');
  }
  for (final entry in expected.entries) {
    switch (entry.key) {
      case 'effectiveStandardFormatKey':
        _expectOptional(
          id,
          entry.key,
          metadata?.effectiveStandardFormatKey,
          entry.value,
        );
      case 'effectiveStandardFormatVersion':
        _expectOptional(
          id,
          entry.key,
          metadata?.effectiveStandardFormatVersion,
          entry.value,
        );
      case 'templateSource':
        _expectOptional(id, entry.key, metadata?.templateSource, entry.value);
      case 'assetContext':
        _expectOptional(id, entry.key, metadata?.assetContext, entry.value);
      case 'language':
        _expectOptional(id, entry.key, metadata?.language, entry.value);
      default:
        fail(
          '$id: unknown metadata expect key ${entry.key} '
          '(known: $supportedMetadataKeys)',
        );
    }
  }
}

/// JSON null expects the property to be `null`; anything else must equal it.
void _expectOptional<T>(String id, String key, T? actual, dynamic expected) {
  if (expected == null) {
    expect(actual, isNull, reason: '$id: metadata.$key is absent, got $actual');
  } else if (expected is T) {
    expect(actual, equals(expected), reason: '$id: metadata.$key, got $actual');
  } else {
    fail('$id: metadata.$key expectation $expected has the wrong type');
  }
}

/// `templateKey`: the served `template.key`.
void checkTemplateKey(String id, dynamic expected, Creative creative) {
  expect(creative.template?.key, equals(expected), reason: '$id: templateKey');
}

/// `contentKeys`: the exact, unordered set of plain content keys (slides and the matched-points
/// entry are not plain contents).
void checkContentKeys(String id, dynamic expected, Creative creative) {
  final plain = creative.contents.map((c) => c.key).toSet().difference({
    'slides',
    matchedPointsContentKey,
  });
  expect(
    plain,
    equals(stringList(expected).toSet()),
    reason: '$id: contentKeys, got ${plain.toList()..sort()}',
  );
}

/// `styleIn`: the served `template.style` is one of the listed styles.
void checkStyleIn(String id, dynamic expected, Creative creative) {
  final allowed = stringList(expected);
  if (allowed.isEmpty) {
    fail('$id: styleIn is an empty list');
  }
  expect(
    allowed,
    contains(creative.template?.style),
    reason: '$id: styleIn, got ${creative.template?.style}',
  );
}

/// `journeyStageKey`: the served creative's `journey.stageKey`.
void checkJourneyStageKey(String id, dynamic expected, Creative creative) {
  expect(
    creative.journey?.stageKey,
    equals(expected),
    reason: '$id: journeyStageKey',
  );
}

List<String> stringList(dynamic value) {
  if (value is! List) {
    fail('expected a list of strings, got $value');
  }
  return value.cast<String>();
}

/// `clickKeys`: the exact set of creative-level click tracker keys (a Carousel has none).
void checkClickKeys(String id, dynamic expected, Creative creative) {
  final served = trackerKeys(creative.tracking.clicks).toSet();
  expect(
    served,
    equals(stringList(expected).toSet()),
    reason: '$id: clickKeys, got ${served.toList()..sort()}',
  );
}

const _slideKeys = [
  'slideId',
  'position',
  'contentKeys',
  'viewKeys',
  'clickKeys',
];

/// `slides`: the ordered, exact list of the served creative's slides. Each element names exactly
/// `slideId`, `position`, `contentKeys`, `viewKeys` and `clickKeys`; the three key lists are exact
/// sets (order not asserted).
void checkSlides(String id, dynamic expected, Creative creative) {
  final want = (expected as List?)?.cast<Map<String, dynamic>>() ?? const [];
  final slides = creative.slides;
  expect(
    slides.length,
    equals(want.length),
    reason: '$id: slide count, got ${slides.length}',
  );
  for (var i = 0; i < want.length && i < slides.length; i++) {
    final w = want[i];
    final slide = slides[i];
    final label = '$id: slide ${i + 1}';
    for (final key in w.keys.where((k) => !_slideKeys.contains(k))) {
      fail('$label: unknown slide expect key $key');
    }
    expect(slide.slideId, equals(w['slideId']), reason: '$label slideId');
    expect(slide.position, equals(w['position']), reason: '$label position');
    expect(
      slide.contents.map((c) => c.key).toSet(),
      equals(stringList(w['contentKeys']).toSet()),
      reason: '$label contentKeys',
    );
    expect(
      trackerKeys(slide.tracking?.views).toSet(),
      equals(stringList(w['viewKeys']).toSet()),
      reason: '$label viewKeys',
    );
    expect(
      trackerKeys(slide.tracking?.clicks).toSet(),
      equals(stringList(w['clickKeys']).toSet()),
      reason: '$label clickKeys',
    );
  }
}

List<String> trackerKeys(List<TrackingItem>? items) =>
    (items ?? const <TrackingItem>[]).map((t) => t.key).toList();

// ---- The `slideChange` step of `slideTracking` (schemaVersion 12) ----

/// Keys of a `slideTracking` step the runner and the fixture interpreter execute.
const slideStepKeys = {
  'slideView',
  'slideClick',
  'fireClick',
  'slideChange', // schemaVersion 12
};

/// Keys of a `slideChange` step: `{"slide": 2, "change": "user"}`.
const slideChangeKeys = {'slide', 'change'};

/// A parsed `slideChange` step: [slide] (1-based) and [change], or [problem] naming why the step
/// is malformed. A refusal to judge, never a guess.
class SlideChangeStep {
  final int? slide;
  final SlideChange? change;
  final String? problem;

  const SlideChangeStep._(this.slide, this.change, this.problem);

  bool get isMalformed => problem != null;
}

/// Reads a `slideChange` step: `{"slide": <1-based int>, "change": "user" | "automatic"}`.
/// Another `change`, a missing, non-int or zero `slide`, an extra key, or a value that is not an
/// object is malformed.
SlideChangeStep parseSlideChange(Object? value) {
  SlideChangeStep malformed(String why) => SlideChangeStep._(null, null, why);
  if (value is! Map) {
    return malformed('slideChange is an object {slide, change} (got $value)');
  }
  final unknown = value.keys.where((k) => !slideChangeKeys.contains(k)).toList()
    ..sort((a, b) => '$a'.compareTo('$b'));
  if (unknown.isNotEmpty) {
    return malformed(
        'slideChange names unknown key ${unknown.first} (known: ${slideChangeKeys.toList()..sort()})');
  }
  final slide = value['slide'];
  if (slide is! int || slide < 1) {
    return malformed('slideChange.slide is a 1-based integer (got $slide)');
  }
  switch (value['change']) {
    case 'user':
      return SlideChangeStep._(slide, SlideChange.user, null);
    case 'automatic':
      return SlideChangeStep._(slide, SlideChange.automatic, null);
    default:
      return malformed(
          'slideChange.change is "user" or "automatic" (got ${value['change']})');
  }
}

/// The `view` key a `slideChange` of [change] sends: `slide_swipe` (user) or `slide_auto_swipe`.
String swipeKey(SlideChange change) =>
    change == SlideChange.user ? 'slide_swipe' : 'slide_auto_swipe';

/// Offline shape problems of a `slideTracking` block's steps: an unknown step key, or a malformed
/// `slideChange`.
List<String> slideTrackingStepProblems(Object? block) {
  if (block is! Map) return const [];
  final problems = <String>[];
  final steps = block['steps'];
  if (steps is List) {
    for (final step in steps) {
      if (step is! Map) {
        problems.add('a slideTracking step is an object (got $step)');
        continue;
      }
      for (final key in step.keys.where((k) => !slideStepKeys.contains(k))) {
        problems.add('slideTracking step names unknown key $key');
      }
      if (step.containsKey('slideChange')) {
        final parsed = parseSlideChange(step['slideChange']);
        if (parsed.isMalformed) {
          problems.add('slideTracking step: ${parsed.problem}');
        }
      }
    }
  }
  return problems;
}
