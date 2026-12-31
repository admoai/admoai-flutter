import 'package:admoai/admoai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/dispatch_recording_client.dart';

// Carousel slide tracking — the helpers a publisher's app calls per slide.
//
// Feature: A Carousel's slides report their own views and clicks
//   As a publisher's tech team
//   I want one call per slide view and per slide click
//   So that each slide is counted once per served response and every tap is billed once
//
// Feature: A user's move and an automatic move are reported apart
//   As a publisher's tech team
//   I want to say who moved the Carousel to the slide now on screen
//   So that a user's swipe and an auto-play advance are counted separately, once per slide
//
//   Scenario: A user swipes to a slide not yet seen
//     When the app reports a user move to slide 2
//     Then the slide's view is sent, then its swipe, and nothing else
//   Scenario: An auto-play timer advances to a slide
//     When the app reports an automatic move to slide 2
//     Then the slide's view is sent, then its auto-swipe, never a swipe
//   Scenario: Each kind of move is counted once per slide per response
//     When the same move to the same slide is reported again
//     Then nothing is sent, and a new response counts again
//   Scenario: The first show is not a move
//     When the app reports slide 1 as viewed
//     Then no swipe of either kind is sent
//
// The shared cross-SDK scenarios (F16-F20) run in `fixture_scenarios_test.dart`; these tests
// pin the same rules on hand-built creatives, plus the edges the manifest does not name.
// Mirrors the iOS suite (`SlideTrackingTests.swift`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> slideJson(
    int n, {
    bool views = true,
    bool clicks = true,
    bool swipe = false,
    bool autoSwipe = false,
  }) {
    return {
      'slideId': 'slide_$n',
      'position': n,
      'contents': <dynamic>[],
      'tracking': {
        if (views || swipe || autoSwipe)
          'views': [
            if (views) {'key': 'slide_view', 'url': 'https://t/slide$n/view'},
            if (swipe) {'key': 'slide_swipe', 'url': 'https://t/slide$n/swipe'},
            if (autoSwipe)
              {
                'key': 'slide_auto_swipe',
                'url': 'https://t/slide$n/autoswipe',
              },
          ],
        if (clicks)
          'clicks': [
            {'key': 'default', 'url': 'https://t/slide$n/click'},
          ],
      },
    };
  }

  Creative creative(List<Map<String, dynamic>> slides) => Creative.fromJson({
        'contents': [
          {'key': 'slides', 'type': 'slides', 'value': slides},
        ],
        'advertiser': {'name': 'Acme'},
        'tracking': {
          'thirdPartyTrackers': [
            {
              'trackerId': 'any',
              'eventType': 'click',
              'matchType': 'any',
              'url': 'https://agency.example/any',
            },
            {
              'trackerId': 'default',
              'eventType': 'click',
              'matchType': 'specific',
              'eventKey': 'default',
              'url': 'https://agency.example/default',
            },
            {
              'trackerId': 'other',
              'eventType': 'click',
              'matchType': 'specific',
              'eventKey': 'save',
              'url': 'https://agency.example/other',
            },
            {
              'trackerId': 'imp',
              'eventType': 'impression',
              'url': 'https://agency.example/imp',
            },
          ],
        },
      });

  (AdMoai, DispatchRecordingClient, List<String>) sdkWithCapture() {
    final received = <String>[];
    final client = DispatchRecordingClient(
      MockClient((request) async {
        received.add(request.url.toString());
        return http.Response('', 200);
      }),
    );
    final sdk = AdMoai.forTesting(
      config: SDKConfig(
        baseUrl: 'https://mock.api.admoai.com',
        apiVersion: '2025-11-01',
      ),
      httpClient: client,
    );
    return (sdk, client, received);
  }

  /// The unawaited fire-and-forget futures need event-loop turns to complete.
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('a slide view is sent once per response', () async {
    final c = creative([slideJson(1)]);
    final (sdk, client, received) = sdkWithCapture();

    sdk.trackSlideView(c.slides[0]);
    sdk.trackSlideView(c.slides[0]);
    await settle();

    expect(client.dispatched, ['https://t/slide1/view']);
    expect(received, ['https://t/slide1/view']);
  });

  test('bulk views send each slide once', () async {
    final c = creative([slideJson(1), slideJson(2), slideJson(3)]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideViews(c.slides);
    sdk.trackSlideViews(c.slides.sublist(1));
    await settle();

    expect(client.dispatched, [
      'https://t/slide1/view',
      'https://t/slide2/view',
      'https://t/slide3/view',
    ]);
  });

  test('a click before the view sends the view, then the click', () async {
    final c = creative([slideJson(1)]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideClick(c.slides[0], c);
    await settle();

    // Dispatch order is the contract; arrival order at the mock is the client's.
    expect(client.dispatched.where((u) => u.startsWith('https://t/')), [
      'https://t/slide1/view',
      'https://t/slide1/click',
    ]);
    expect(client.dispatched, hasLength(4), reason: 'view, click, 2 fan-out');
  });

  test('a click after the view sends only the click', () async {
    final c = creative([slideJson(1)]);
    final (sdk, client, _) = sdkWithCapture();
    sdk.trackSlideView(c.slides[0]);
    await settle();
    client.dispatched.clear();

    sdk.trackSlideView(c.slides[0]);
    sdk.trackSlideClick(c.slides[0], c);
    await settle();

    expect(client.dispatched.where((u) => u.startsWith('https://t/')), [
      'https://t/slide1/click',
    ]);
    expect(client.dispatched, hasLength(3), reason: 'click + 2 fan-out');
  });

  test(
    'a tap on a slide without a click tracker still counts its view',
    () async {
      final c = creative([slideJson(1, clicks: false)]);
      final (sdk, client, _) = sdkWithCapture();

      sdk.trackSlideClick(c.slides[0], c);
      sdk.trackSlideClick(c.slides[0], c);
      await settle();

      expect(
        client.dispatched,
        ['https://t/slide1/view'],
        reason: 'the tap proves the slide was seen; no click, no fan-out',
      );
    },
  );

  test(
    'every click fans out the applicable third-party trackers once',
    () async {
      final c = creative([slideJson(1)]);
      final (sdk, client, _) = sdkWithCapture();

      sdk.trackSlideClick(c.slides[0], c);
      sdk.trackSlideClick(c.slides[0], c);
      await settle();

      expect(
        client.dispatched,
        hasLength(7),
        reason: 'view, 2 clicks, 4 fan-out',
      );
      final thirdParty = client.dispatched
          .where((u) => u.startsWith('https://agency.example/'))
          .toList()
        ..sort();
      expect(thirdParty, [
        'https://agency.example/any',
        'https://agency.example/any',
        'https://agency.example/default',
        'https://agency.example/default',
      ]);
    },
  );

  test('a slide with two default clicks sends both but fans out once per tap',
      () async {
    final c = creative([
      {
        'slideId': 'slide_1',
        'position': 1,
        'contents': <dynamic>[],
        'tracking': {
          'views': [
            {'key': 'slide_view', 'url': 'https://t/slide1/view'},
          ],
          'clicks': [
            {'key': 'default', 'url': 'https://t/slide1/click-a'},
            {'key': 'default', 'url': 'https://t/slide1/click-b'},
          ],
        },
      },
    ]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideClick(c.slides[0], c);
    await settle();

    final firstParty = client.dispatched
        .where((u) => u.startsWith('https://t/'))
        .toList()
      ..sort();
    expect(firstParty, [
      'https://t/slide1/click-a',
      'https://t/slide1/click-b',
      'https://t/slide1/view',
    ]);
    final thirdParty = client.dispatched
        .where((u) => u.startsWith('https://agency.example/'))
        .toList()
      ..sort();
    expect(thirdParty, [
      'https://agency.example/any',
      'https://agency.example/default',
    ]);
  });

  test('a slide view never fans out third-party trackers', () async {
    final c = creative([slideJson(1), slideJson(2)]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideViews(c.slides);
    await settle();

    expect(client.dispatched, hasLength(2));
    expect(client.dispatched.every((u) => u.startsWith('https://t/')), isTrue);
  });

  test('a slide without tracking is a no-op', () async {
    final c = creative([
      {'slideId': 'slide_1', 'position': 1, 'contents': <dynamic>[]},
      slideJson(2, views: false, clicks: false),
    ]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideViews(c.slides);
    sdk.trackSlideClick(c.slides[0], c);
    sdk.trackSlideClick(c.slides[1], c);
    await settle();

    expect(
      client.dispatched,
      isEmpty,
      reason: 'no tracker at all: nothing to send, and no fan-out',
    );
  });

  test('slide and pin views keep independent ledgers', () async {
    // The same URL is a pin view and a slide view: claiming it as one must not claim it as
    // the other.
    final c = Creative.fromJson({
      'contents': [
        {
          'key': 'slides',
          'type': 'slides',
          'value': [
            {
              'slideId': 'slide_1',
              'position': 1,
              'contents': <dynamic>[],
              'tracking': {
                'views': [
                  {'key': 'slide_view', 'url': 'https://t/shared'},
                ],
              },
            },
          ],
        },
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
                'views': [
                  {'key': 'default', 'url': 'https://t/shared'},
                ],
              },
            },
          ],
        },
      ],
      'advertiser': {'name': 'Acme'},
      'tracking': <String, dynamic>{},
    });
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackPointView(c.matchedPoints[0]);
    sdk.trackSlideView(c.slides[0]);
    sdk.trackPointView(c.matchedPoints[0]);
    sdk.trackSlideView(c.slides[0]);
    await settle();

    expect(
        client.dispatched,
        [
          'https://t/shared',
          'https://t/shared',
        ],
        reason: 'once as a pin, once as a slide');
  });

  /// The Carousel has no creative-level click: `fireClick` records nothing for it, and the
  /// third-party trackers do not fan out for a click the creative cannot record.
  test('fireClick on a creative without a click sends nothing', () async {
    final c = creative([slideJson(1)]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.fireClick(c.tracking);
    await settle();

    expect(client.dispatched, isEmpty);
  });

  Map<String, dynamic> richSlide({bool withDefault = true}) => {
        'slideId': 'slide_rich',
        'position': 1,
        'contents': <dynamic>[],
        'tracking': {
          'views': [
            {'key': 'slide_view', 'url': 'https://t/rich/view'},
            {'key': 'slide_shown_custom', 'url': 'https://t/rich/shown'},
          ],
          'clicks': [
            {'key': 'save_offer', 'url': 'https://t/rich/save'},
            if (withDefault) {'key': 'default', 'url': 'https://t/rich/click'},
          ],
        },
      };

  test(
    'a slide view sends only its slide_view, never a template-added view',
    () async {
      final c = creative([richSlide()]);
      final (sdk, client, _) = sdkWithCapture();

      sdk.trackSlideView(c.slides[0]);
      await settle();

      expect(client.dispatched, ['https://t/rich/view']);
    },
  );

  test(
      'a tap sends the pending slide_view then only the default click, '
      'and fans out only default and any trackers', () async {
    final c = creative([richSlide()]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideClick(c.slides[0], c);
    await settle();

    expect(client.dispatched.take(2).toList(), [
      'https://t/rich/view',
      'https://t/rich/click',
    ]);
    expect(client.dispatched, isNot(contains('https://t/rich/save')));
    expect(client.dispatched, isNot(contains('https://t/rich/shown')));
    expect(client.dispatched.skip(2).toSet(), {
      'https://agency.example/any',
      'https://agency.example/default',
    });
    expect(client.dispatched, hasLength(4));
  });

  test(
    'a slide whose only click is a template one counts the view alone',
    () async {
      final c = creative([richSlide(withDefault: false)]);
      final (sdk, client, _) = sdkWithCapture();

      sdk.trackSlideClick(c.slides[0], c);
      await settle();

      expect(client.dispatched, ['https://t/rich/view']);
    },
  );
  // ---- slide changes ----

  Creative swipeCreative([int slides = 2]) => creative([
        for (var n = 1; n <= slides; n++)
          slideJson(n, swipe: true, autoSwipe: true),
      ]);

  test('a user move to an unseen slide sends the view then the swipe',
      () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    await settle();

    expect(client.dispatched, [
      'https://t/slide2/view',
      'https://t/slide2/swipe',
    ]);
  });

  test('an automatic move sends the view then the auto-swipe, never the swipe',
      () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[1], SlideChange.automatic);
    await settle();

    expect(client.dispatched, [
      'https://t/slide2/view',
      'https://t/slide2/autoswipe',
    ]);
    expect(client.dispatched, isNot(contains('https://t/slide2/swipe')));
  });

  test('a user move to an already viewed slide sends only the swipe', () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();
    sdk.trackSlideView(c.slides[1]);
    await settle();
    client.dispatched.clear();

    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    await settle();

    expect(client.dispatched, ['https://t/slide2/swipe']);
  });

  test('the same move to the same slide is sent once per response', () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    sdk.trackSlideChange(c.slides[0], SlideChange.automatic);
    sdk.trackSlideChange(c.slides[0], SlideChange.automatic);
    await settle();

    expect(client.dispatched, [
      'https://t/slide2/view',
      'https://t/slide2/swipe',
      'https://t/slide1/view',
      'https://t/slide1/autoswipe',
    ]);
  });

  test('a user move then an automatic move to one slide sends each kind once',
      () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    sdk.trackSlideChange(c.slides[1], SlideChange.automatic);
    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    sdk.trackSlideChange(c.slides[1], SlideChange.automatic);
    await settle();

    expect(client.dispatched, [
      'https://t/slide2/view',
      'https://t/slide2/swipe',
      'https://t/slide2/autoswipe',
    ]);
  });

  test('the first show sends no swipe of either kind', () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideView(c.slides[0]);
    sdk.trackSlideViews(c.slides);
    await settle();

    expect(client.dispatched, [
      'https://t/slide1/view',
      'https://t/slide2/view',
    ]);
  });

  test(
      'a slide without swipe entries sends the view only, and an untracked '
      'slide nothing', () async {
    final c = creative([
      slideJson(1),
      {'slideId': 'slide_2', 'position': 2, 'contents': <dynamic>[]},
    ]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[0], SlideChange.user);
    sdk.trackSlideChange(c.slides[0], SlideChange.automatic);
    sdk.trackSlideChange(c.slides[1], SlideChange.user);
    sdk.trackSlideChange(c.slides[1], SlideChange.automatic);
    await settle();

    expect(
      client.dispatched,
      ['https://t/slide1/view'],
      reason: 'an older engine: the view only, nothing throws',
    );
  });

  test('a slide change with no tracking at all is a no-op', () async {
    final c = creative([slideJson(1, views: false, clicks: false)]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[0], SlideChange.user);
    await settle();

    expect(client.dispatched, isEmpty);
  });

  test('a slide change never fans out third-party trackers', () async {
    final c = swipeCreative();
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(c.slides[0], SlideChange.user);
    sdk.trackSlideChange(c.slides[1], SlideChange.automatic);
    await settle();

    expect(client.dispatched, hasLength(4));
    expect(client.dispatched.every((u) => u.startsWith('https://t/')), isTrue);
  });

  test('a new response counts the same slide again', () async {
    final first = swipeCreative();
    final second = creative([
      {
        'slideId': 'slide_1',
        'position': 1,
        'contents': <dynamic>[],
        'tracking': {
          'views': [
            {'key': 'slide_view', 'url': 'https://t/r2/slide1/view'},
            {'key': 'slide_swipe', 'url': 'https://t/r2/slide1/swipe'},
          ],
        },
      },
    ]);
    final (sdk, client, _) = sdkWithCapture();

    sdk.trackSlideChange(first.slides[0], SlideChange.user);
    await settle();
    client.dispatched.clear();
    sdk.trackSlideChange(second.slides[0], SlideChange.user);
    await settle();

    expect(client.dispatched, [
      'https://t/r2/slide1/view',
      'https://t/r2/slide1/swipe',
    ]);
  });

  test('interleaved moves and views send the view once and before the swipe',
      () async {
    final c = swipeCreative(1);
    final (sdk, client, _) = sdkWithCapture();
    final slide = c.slides[0];

    await Future.wait([
      for (var i = 0; i < 16; i++)
        Future<void>(() {
          if (i % 3 == 0) {
            sdk.trackSlideView(slide);
          } else {
            sdk.trackSlideChange(
              slide,
              i % 2 == 0 ? SlideChange.user : SlideChange.automatic,
            );
          }
        }),
    ]);
    await settle();

    final urls = client.dispatched;
    expect(urls.where((u) => u == 'https://t/slide1/view'), hasLength(1));
    expect(urls.where((u) => u == 'https://t/slide1/swipe'), hasLength(1));
    expect(urls.where((u) => u == 'https://t/slide1/autoswipe'), hasLength(1));
    expect(urls.first, 'https://t/slide1/view');
  });
}
