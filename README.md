# AdMoai Flutter SDK

[![pub package](https://img.shields.io/pub/v/admoai.svg)](https://pub.dev/packages/admoai)
[![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20Android-blue.svg)](https://pub.dev/packages/admoai)
[![Dart](https://img.shields.io/badge/Dart-3.6%2B-blue.svg)](https://dart.dev)
[![Flutter](https://img.shields.io/badge/Flutter-3.27%2B-blue.svg)](https://flutter.dev)
[![Conventional Commits](https://img.shields.io/badge/Conventional%20Commits-1.0.0-yellow.svg)](https://conventionalcommits.org)

AdMoai Flutter SDK is a cross-platform advertising solution that enables seamless integration of native and video ads into Flutter applications. The SDK provides a robust API for requesting and displaying various ad formats with advanced targeting capabilities.

## Features

- **Native Ads** - Multiple template types (wide, image+text, text-only, carousel)
- **Admoai standard formats** - Native Display, Carousel, Tap-to-expand, Branded Assets, Standard Video
  and Sponsored Pin Locations, plus templates based on a standard. Read
  [Admoai standard formats](#admoai-standard-formats): the SDK draws none of them, and it never
  fires a beacon on its own
- **Video Ads** - JSON, VAST Tag, and VAST XML delivery methods, with `Format.video` placement filter
- **Journey Ads** - Multi-stage, single-brand trip journeys via `sessionId` / `journeyOpt` and read-only `creative.journey` metadata (requires `apiVersion: "2025-11-01"`)
- **Sponsored Pin Locations** – Promote an advertiser's real places as pins on your map.
  Read [Sponsored Pin Locations](#sponsored-pin-locations) before integrating: the SDK
  renders nothing and never infers that a pin was seen, so the measurement contract is
  yours to honour
- **Lead Generation** - A native creative that opens a hosted lead form in an SDK-owned secure web view; read [Lead Generation forms](#lead-generation-forms) (requires `apiVersion: "2025-11-01"`)
- **Save to Wallet** - A native creative whose tap leads to a pass for the viewer's phone wallet, with no wallet code in your app; read [Save to Wallet](#save-to-wallet) (declare it first; requires `apiVersion: "2025-11-01"`)
- **Rich Targeting** - Geo, current-location, destination, and custom key-value targeting
- **GDPR Compliance** - Built-in user consent management
- **Event Tracking** - Impressions, clicks, video quartiles, Carousel slide views and swipes (manual and automatic), and custom events
- **Open Measurement** - Pass-through support for third-party verification scripts (IAS, DoubleVerify, …)
- **Flexible Templates** - Customizable ad layouts and formats
- **Locale-aware** - `defaultLanguage` config propagates `Accept-Language` on every request
- **Configurable transport** - Per-knob timeouts (request / connect / receive) and pluggable `http.Client`
- **Per-Request Control** - Override user/device data collection per request

## Requirements

- **Flutter** 3.27+
- **Dart** 3.6+
- **iOS** 14.0+ / **Android** API 21+

## Installation

Add this to your package's pubspec.yaml file:

```yaml
dependencies:
  admoai: ^0.11.0
```

Then run:

```bash
flutter pub get
```

## Quick Start

### 1. Initialize the SDK

```dart
final config = SDKConfig(
  baseUrl: "https://api.admoai.com",
  apiVersion: "2025-11-01",
);

final sdk = await AdMoai.initialize(config: config);
```

### 2. Configure User Settings (Optional)

```dart
sdk.setUserConfig(
  id: "user_123",
  ip: "203.0.113.1",
  timezone: "UTC",
  consent: Consent(gdpr: true),
);
```

### 3. Build and Send a Request

```dart
final request = sdk.createRequestBuilder()
    .addPlacement(key: "home")
    .addPlacement(key: "promotions", format: Format.native)
    .addGeoTargeting(2643743)
    .addCustomTargeting(key: "category", value: "news")
    .build();

final response = await sdk.requestAds(request);

response.body.data?.forEach((decision) {
  decision.creatives?.forEach((creative) {
    // Render creative
  });
});
```

### 4. Extract Content

```dart
final headline = creative.contents.getContent("headline")?.value;
final imageUrl = creative.contents.getContent("coverImage")?.value;
final videoAsset = creative.contents.getContent("video_asset")?.value;
```

### 5. Track Events

```dart
// Impressions
sdk.fireImpression(creative.tracking);

// Clicks
sdk.fireClick(creative.tracking);

// Video quartiles
sdk.fireVideoEvent(creative.tracking, "start");
sdk.fireVideoEvent(creative.tracking, "first_quartile");
sdk.fireVideoEvent(creative.tracking, "midpoint");
sdk.fireVideoEvent(creative.tracking, "third_quartile");
sdk.fireVideoEvent(creative.tracking, "complete");

// Custom events
sdk.fireCustomEvent(creative.tracking, "companionOpened");
```

Nothing is fired automatically — you decide when each event happens. All `fire*`
methods are fire-and-forget: they return `void`, dispatch in the background, and
never throw into your code.

### 6. Clean Up on Logout

```dart
sdk.clearUserConfig();
sdk.clearDeviceConfig();
sdk.clearAppConfig();
```

---

## Configuration Reference

### SDKConfig

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `baseUrl` | String | Required | Decision Engine API endpoint |
| `apiVersion` | String? | `null` | Engine API version. `"2025-11-01"` gates Journey Ads, video ads, POI / destination targeting, mid-flight campaign changes, Open Measurement and the `format` placement filter |
| `defaultLanguage` | String? | `null` | Sent as `Accept-Language` on every request |
| `requestTimeout` | Duration | 10s | Per-request timeout |
| `connectTimeout` | Duration | 10s | Connection timeout (default HTTP client only) |
| `receiveTimeout` | Duration | 10s | Idle timeout (default HTTP client only) |
| `logger` | Logger | SDK default | Custom logger instance |
| `collectDeviceSignals` | bool | `false` | Opt-in: read the device's mobile carrier and category (phone, tablet, other) and send them as `device.carrier` / `device.category` |

**Device carrier and category are opt-in.** The default SDK never sends them. A workspace without
audience signals enabled rejects a request that carries them, so an app that sent them before its
workspace is ready would get no ads. Turn collection on once audience signals are enabled for your
workspace, or set the values by hand; a value set by hand is sent with or without the flag:

```dart
final sdk = await AdMoai.initialize(
  config: SDKConfig(
    baseUrl: 'https://api.admoai.com',
    apiVersion: '2025-11-01',
    collectDeviceSignals: true,
  ),
);

// Or by hand:
sdk.setDeviceConfig(carrier: 'Example Mobile', category: DeviceCategory.phone);
```

`AdMoai.initialize` additionally accepts `sessionId` (the sticky Journey session —
see [Journey Ads](#journey-ads)) and `httpClient` (a custom
`http.Client`).

---

## API version

`apiVersion` in `SDKConfig` chooses which version of the decision API answers your app. It is
optional. When you set it, the SDK sends it as a version header with every request; when you do not,
the SDK sends no version and the engine answers with its default version.

**From 4 January 2027 the default version is `2025-11-01`.** An app that sets no `apiVersion` then
gets what an app that sets `2025-11-01` gets.

| What your app sets | What answers it |
|---|---|
| `apiVersion` `"2025-11-01"` (recommended) | `2025-11-01`, as before |
| `apiVersion` `"2025-01-01"` | `2025-01-01`, as before, until that version is retired. A retired version answers HTTP 410, so plan to move to `2025-11-01` |
| no `apiVersion` | `2025-11-01` from 4 January 2027; `2025-01-01` before |

Setting `"2025-11-01"` is still the safest choice: your app keeps the same answers whatever the
default is.

### What changes for an app that sets no `apiVersion`

From 4 January 2027 such an app can see these differences:

- **A placement asked without `format` can be answered by any format.** Before, it got native ads
  only. Now it can get a video (JSON, VAST tag or VAST XML), a Carousel or another Admoai standard
  format. Lead Generation forms and Preference Collector surveys still come only to an app that
  declares it can open them. If your app renders native ads only, ask for native, as in the example
  below.
- **A Carousel comes with its slides**, as one `group` content entry with tracking for each slide
  (see [Carousel](#carousel)). Before, it came without its slides, or not at all.
- **A Sponsored Pin ad needs a distance search.** A request with no distance search gets no Sponsored
  Pin ad: another ad can win the slot, or no ad comes back. A request with one gets the campaign's
  pins (see [Sponsored Pin Locations](#sponsored-pin-locations)).
- **Destination and point-of-interest targeting apply.** An ad targeted only by a destination or a
  point of interest serves only to requests that match it. Before, it served to every request.
- **An ad whose third-party trackers cannot be used is not served,** and its slot comes back empty.
  The trackers of an ad that is served are fired by the SDK for you (see
  [Third-party Event Trackers](#third-party-event-trackers-automatic)).
- **A malformed destination or distance in the targeting is refused** with HTTP 422, so the call
  returns an error instead of ads. Before, both were ignored.
- **A request with a `sessionId` can be answered by a Journey Ad**, or get no ad (see
  [Journey Ads](#journey-ads)). A request without one is not affected.
- **Responses carry more fields**, such as `delivery`, `vast`, video tracking events, third-party
  trackers and more metadata. The SDK reads them; your app needs no change.

Example: pin the version, and ask for native ads on a placement that renders only native ads.

```dart
final sdk = await AdMoai.initialize(
  config: SDKConfig(
    baseUrl: "https://api.admoai.com",
    apiVersion: "2025-11-01", // the same answers before and after 4 January 2027
  ),
);

final request = sdk.createRequestBuilder()
    .addPlacement(key: "home", format: Format.native) // native only: no video, no Carousel
    .build();
```

## Video Ad Support

The SDK supports three video delivery methods:

| Delivery | Response Field | Tracking |
|----------|----------------|----------|
| **JSON** | `video_asset` content key | SDK methods (`fireVideoEvent`) |
| **VAST Tag** | `vast.tagUrl` | Manual HTTP GET |
| **VAST XML** | `vast.xmlBase64` | Manual HTTP GET |

### Detecting Video Ads

```dart
creative.isJsonDelivery()
creative.isVastTagDelivery()
creative.isVastXmlDelivery()

final videoUrl = creative.contents.getContent("video_asset")?.value;
final vastTagUrl = creative.getVastTagUrl();
final vastXmlBase64 = creative.getVastXmlBase64();
```

### Video Tracking Events

**Important**: Always fire the **impression** event first when the ad is displayed, then fire video-specific events as playback progresses.

| Event | When to Fire | Key |
|-------|--------------|-----|
| **Impression** | Ad displayed (before playback) | `default` |
| Start | Video begins playing (0%) | `start` |
| First Quartile | 25% progress | `first_quartile` |
| Midpoint | 50% progress | `midpoint` |
| Third Quartile | 75% progress | `third_quartile` |
| Complete | Video ends (98%) | `complete` |
| Skip | User skips | `skip` |

```dart
sdk.fireImpression(creative.tracking);
sdk.fireVideoEvent(creative.tracking, "start");
sdk.fireVideoEvent(creative.tracking, "first_quartile");
sdk.fireVideoEvent(creative.tracking, "midpoint");
sdk.fireVideoEvent(creative.tracking, "third_quartile");
sdk.fireVideoEvent(creative.tracking, "complete");
```

### Video Helper Methods

```dart
final isSkippable = creative.isSkippable();
final skipOffset = creative.getSkipOffset();   // String?
```

Both read the engine-owned `creative.metadata` first and fall back to the creative's
content fields. For a typed value, read `creative.metadata?.isSkippable` (`bool?`)
and `creative.metadata?.skipOffsetSeconds` (`int?`) directly.

---

## Event Tracking

**The SDK never fires anything automatically, except the Lead Generation form's own events**
(see [Lead Generation forms](#lead-generation-forms)). You call a `fire*` method when the
event happens in your UI. Each one fires the URL the server returned — never
parse, rebuild, or append to a tracking URL; the identity is inside the opaque
`?e=` token. The SDK adds optional timing values of its own to Admoai tracking
events; you do not need to do anything. It fires the URL as returned, plus those
timing values.

All `fire*` methods are **fire-and-forget**: they return `void`, dispatch on the
SDK's own scope, and never throw into the caller. Network failures are logged, not
surfaced — so there is no return value to retry on. If you need a retry, call the
method again with the same `Tracking` object; the identical URL is re-fired.

Each beacon your app fires is attempted **once**: the Flutter SDK does not retry a
failed beacon for any format (native, video, Sponsored Pin, Journey, carousel),
whereas the native Android SDK retries failed beacons. The Lead Generation form's own
events are the exception: the SDK fires them with three attempts (see the tracking
table in [Lead Generation forms](#lead-generation-forms)). On a flaky
connection a Flutter app can therefore count fewer events than a native Android
app for the same traffic. A retry across all formats is tracked in
[admoai-flutter#139](https://github.com/admoai/admoai-flutter/issues/139).

A click beacon records the click and nothing else. The tracking endpoint answers
a click with a `302` to the creative's destination, which is meant for browsers;
the SDK takes that response as final and never requests the destination. Opening
it is your app's job — call `fireClick` and navigate from the creative's contents.

### Available Methods

```dart
sdk.fireImpression(creative.tracking);                        // optional: key: "default"
sdk.fireClick(creative.tracking);                             // optional: key: "default"
sdk.fireVideoEvent(creative.tracking, "start");
sdk.fireCustomEvent(creative.tracking, "companionOpened");
if (creative.hasCompletionUrl) sdk.fireCompletion(creative.tracking, key: creative.tracking.completions!.first.key); // Journey custom_event deals; never hard-code the key
sdk.fireTracking(url);                                         // fire a URL you already hold

// Carousel slides (see Carousel): the first slide shown, every move, every tap that opens
sdk.trackSlideView(slide);
sdk.trackSlideChange(slide, SlideChange.user);                // SlideChange.automatic when your timer moved it
sdk.trackSlideClick(slide, creative);
```

`fireCustom` is a deprecated alias of `fireCustomEvent`, kept for compatibility and
removed in 1.0.0.

### Tracking Keys

Each tracking type supports multiple keys. Use `"default"` for standard events or specify custom keys defined in your campaign configuration.

### Third-party Event Trackers (automatic)

#### Why this exists commercially

Advertisers often buy through an agency, and the agency counts impressions and
clicks on **its own ad server** (Google CM360 and similar) before it will activate
or renew a campaign. Their trafficking sheet supplies fixed measurement URLs —
"GET this URL of mine every time the ad is shown". Without a safe way to fire
those URLs, campaigns stall at activation. This feature closes that gap, and **it
asks nothing of your integration**: if your app already calls
`fireImpression`/`fireClick` at the right moments, agency measurement works the
day the campaign is configured.

#### What the SDK does — and never does

- It **does** fire each matching third-party URL automatically when you call
  `fireImpression(tracking)` or `fireClick(tracking, key: …)`. Your call sites do
  not change.
- It **never** fires anything on its own — no view-lifecycle hooks, no visibility
  detection. You still decide when an impression or click happened, exactly as
  before.
- It **never** lets a third-party tracker affect your app: dispatch is
  fire-and-forget on a separate, dedicated HTTP client, so a slow or dead agency
  server cannot delay rendering, the Admoai beacon, or the other trackers.

#### What arrives in the response

Under `X-Decision-Version: 2025-11-01`, a creative that carries trackers gains one
extra, read-only list. There are exactly three shapes:

```jsonc
"tracking": {
  "impressions": [...], "clicks": [...],            // canonical — unchanged
  "thirdPartyTrackers": [                            // absent when the campaign has none
    { "trackerId": "tpt_…", "eventType": "impression", "url": "https://…" },
    { "trackerId": "tpt_…", "eventType": "click", "matchType": "any", "url": "https://…" },
    { "trackerId": "tpt_…", "eventType": "click", "matchType": "specific",
      "eventKey": "cta_tap", "url": "https://…" }
  ]
}
```

You can read `creative.tracking.thirdPartyTrackers` (e.g. to display in a debug
screen), but you never fire these yourself — the helpers own dispatch.

#### When exactly a tracker fires — and why

| Your call | What fires alongside the canonical beacon |
|---|---|
| `fireImpression(tracking)` | every `eventType: "impression"` tracker |
| `fireClick(tracking, key: 'anyValidKey')` | every `matchType: "any"` click tracker |
| `fireClick(tracking, key: 'cta_tap')` | the above **plus** every `matchType: "specific"` tracker whose `eventKey == 'cta_tap'` |
| A key with **no canonical URL** | **nothing** — canonical or third-party |

The "specific" shape exists because an operator can tie a tracker to one named
click event (say, the CTA button) instead of every tap on the card — the agency
then counts CTA engagement, not card touches.

Worked example — same code you already have:

```dart
// Ad displayed:
sdk.fireImpression(creative.tracking);
// → 1 Admoai impression beacon + 1 GET per impression tracker

// User taps the CTA (a click event your template names "cta_tap"):
sdk.fireClick(creative.tracking, key: 'cta_tap');
// → 1 Admoai click beacon + every any-click tracker + the cta_tap-specific trackers
```

#### The guarantees behind the counts

Agencies reconcile their numbers against Admoai reporting, so dispatch is
deliberately strict:

- **One attempt per matching unique URL per invocation.** No retries, no queuing,
  no re-fire on app lifecycle. Calling `fireImpression` twice fires everything
  twice — by design, the SDK never second-guesses your event reporting.
- **Third-party can never out-count Admoai**: trackers fire only when the
  canonical beacon for that key fires.
- **The URL goes out byte-identical** to what the operator stored. A URL the
  platform cannot represent verbatim (e.g. a raw `%%MACRO%%` placeholder) is
  discarded rather than fired mutated — a corrupted URL would silently skew the
  agency's counts.
- **Credential isolation**: a plain GET on a dedicated client — no Admoai or SDK
  identity headers, no cookies, redirects never followed. The agency sees an
  anonymous hit, never your users' or Admoai's identity.
- **Privacy**: tracker URLs never appear in SDK logs (outcomes log the
  `trackerId` only).

#### What can you configure? Nothing — by design

There is no opt-in, no opt-out, and no per-tracker setting on the SDK side. Which
trackers exist, on which events, is entirely a campaign-configuration decision
made in the Ad Manager by the people trafficking the campaign — the SDK is a
faithful dispatcher. Older SDK versions simply ignore the field, so upgrading is
the only integration step that exists.

#### "Why didn't my tracker fire?"

1. **Wrong API version** — the field is only served under
   `X-Decision-Version: 2025-11-01`.
2. **The key had no canonical URL** — an unknown key is a safe no-op for
   everything.
3. **A `specific` tracker on a different key** — it only fires when the reported
   key equals its `eventKey`.
4. **The URL is not a plain, final HTTPS URL** — macro placeholders and malformed
   URLs are discarded (check the campaign configuration).
5. **VAST-delivered video** — the engine never serves third-party trackers with
   VAST creatives; the player owns those beacons.

---

## Journey Ads

A **Journey Ad** is a single-advertiser takeover spanning several screens
of one user session (e.g. pre-ride → in-ride → post-ride). Instead of an
independent decision per placement, one advertiser holds the journey: the engine
walks the user through an ordered set of **stages**, keeps progress against the
`sessionId` you supply, and suppresses competing ads on the placements it owns
until the journey ends.

> **Requires `2025-11-01` or later**: set `apiVersion: "2025-11-01"`, or leave it
> unset from 4 January 2027, when the engine's default is `2025-11-01`. On `2025-01-01` the engine
> **silently** ignores the Journey fields and serves normal ads — no error, no
> empty response. The SDK logs a warning if you send Journey context without an
> `apiVersion`. Journey fields are fully additive, so existing integrations keep
> working unchanged.

`2025-11-01` is not only about Journey Ads. It gates several capabilities, so
unless you have a specific reason not to, set it: **Journey Ads**, **video ads**,
**POI / destination targeting**, **mid-flight campaign changes**, **Open
Measurement** support, and the **format filter**.

<!-- MIRRORED SECTION START — this Journey Ads guide is duplicated in admoai-ios, admoai-android
     (sdk/README.md) and admoai-flutter. Prose must stay equivalent in all three; only the code
     samples differ. Change all three together. -->

### Why your integration matters commercially

A Journey Ad is **one advertiser buying one user's activity as a single deal**, usually
priced **CPT** (cost per trip) — the advertiser pays once for the whole journey, not
per impression. In exchange, competing ads are suppressed on the placements the journey
owns.

That moves real commercial weight into your app:

| If your app… | Consequence |
|---|---|
| Sends a different `sessionId` per screen | The journey restarts at stage 1 forever. The advertiser's multi-screen story never happens and the campaign under-delivers. |
| Never fires the completion beacon (on `custom_event` deals) | The journey never completes, so **CPT revenue is never recorded**. |
| Fills a journey-owned slot with a different advertiser's ad when the journey returns no ad | Breaks the single-brand exclusivity the advertiser paid for. |
| Uses journey metadata (stage keys, node ids) to drive app logic or layout | Breaks silently the moment someone edits the campaign. |

**None of this raises an error at request time.** Requests succeed, ads appear, and the
problem only shows up later in reporting — which is why the checklist and the checks
at the end of this section matter more than usual.

### What the SDK does, and never does

Everything about journeys is server-owned. The SDK has exactly three jobs.

| The SDK does | The SDK never does |
|---|---|
| Forwards `sessionId` and `journeyOpt` on the request | Generate, rotate, or persist a `sessionId` |
| Exposes read-only journey metadata off the served creative | Decide which stage serves next, or track progress |
| Fires the exact tracking URLs the engine returned, when you tell it to | Fire anything automatically, or on a timer |
| Reports a no-ad faithfully | Substitute a cached, local, or house ad |
| — | Infer completion, eligibility, or billing |

If you find yourself running a state machine, inferring a stage, or rebuilding a
tracking URL, something has gone wrong.

### The one rule: one session id, every call

This is the first Admoai feature where a **sequence** of calls behaves differently
from a set of unrelated ones — and the only part you have to get right.

**Every request belonging to one user session must carry the same `sessionId`.**

Two ways to get it wrong, both silent:

| Mistake | What happens |
|---|---|
| A *different* `sessionId` on a later screen | The engine sees a new session and **restarts** the journey from stage 1. The user sees stage 1 again and never reaches the end. |
| *No* `sessionId` at all | Journeys **never activate**. You keep serving normal ads. This is the safe default — nothing breaks, you just get no journeys. |

### What a session actually is

The most common mistake is reaching for something identity-shaped — a login, a user id,
an app launch. **A session is one activity, not one user and not one app run.** Define it
as the thing that starts and finishes in your product, because that is the unit the
advertiser is buying.

Examples, **not prescriptions** — pick the equivalent in your own product:

| Product | One `sessionId` = | Starts | Ends |
|---|---|---|---|
| Ride-hailing | one ride | user opens the booking flow | ride completed or cancelled |
| Delivery | one order | checkout begins | order delivered |
| Micromobility | one trip | unlock | lock / trip ends |

Two consequences worth internalising:

- **Login is usually the wrong boundary.** A user who takes three rides today should
  produce three `sessionId` values, not one — otherwise all three collapse into a single
  journey.
- **Concurrent activities need separate ids.** If your product allows two live orders at
  once, give each its own `sessionId` (a per-request override is the simplest way). One
  id for both makes them share one journey and one stage pointer.

### 1. The `sessionId` contract

```dart
final sdk = await AdMoai.initialize(
  config: SDKConfig(baseUrl: '...', apiVersion: '2025-11-01'),
  sessionId: 'sess_abc123', // sticky: inherited by every builder from here on
);
```

- **You own it.** The SDK never creates or changes it.
- **It is sticky.** Set it once and every builder created afterwards carries it;
  rebuilding a request never regenerates it.
- **Override or clear per request** when you need to:

  ```dart
  final request = sdk
      .createRequestBuilder()
      .addPlacement(key: 'in_ride_map_banner')
      .setSessionId('sess_other')  // this request only
      .build();

  final noJourney = sdk
      .createRequestBuilder()
      .addPlacement(key: 'home')
      .clearSessionId()            // this request only
      .build();
  ```

- **When to rotate it** (i.e. start a new journey): a new app launch, login,
  logout, or when the business activity genuinely ends (the trip finished, the
  order was delivered). Rotating on every screen restarts the journey; never
  rotating across genuinely separate activities blends them into one.
- **Maximum 256 UTF-8 bytes.** Longer values are sent as-is, but the engine treats
  them as absent and Journey is disabled for that request. The SDK logs a
  **PII-safe** warning — a reason token only, never the value.
- **It is PII, and it is not a user id.** Use an opaque, rotating identifier. Do
  not reuse your `user.id`, and do not log it.

### 2. The three `journeyOpt` states

```dart
.setJourneyOpt(JourneyOpt.optIn)   // "give me a journey"
.setJourneyOpt(JourneyOpt.optOut)  // "no journeys for this session"
// or omit setJourneyOpt entirely
```

> ⚠️ **Omitting `journeyOpt` is permissive, not neutral.** With a `sessionId`
> present and no `journeyOpt`, journeys **may serve** and an already-active journey
> **continues**. Only `JourneyOpt.optOut` suppresses them. This is the single most
> likely misreading of this API.
>
> So if you want a request that definitely has no journey — a control, a
> screenshot, a diagnostic — send **no `sessionId` at all**. An "opt-out" that
> merely omits `journeyOpt` does the opposite of what it looks like.

**Opt-out *ends* a journey rather than pausing it.** A later opt-in cannot resume
it — the engine mints a **new** `journeyInstanceId` and starts over. Completed
journeys are terminal for the same reason.

> **The exception to "omitted is permissive".** Once a session has explicitly opted
> out, that refusal is remembered. Later requests that simply **omit** `journeyOpt`
> do **not** re-enable journeys for it — the session must re-consent with an explicit
> `JourneyOpt.optIn`. So a consent toggle that sends `optOut` when off and *nothing*
> when on will leave journeys permanently disabled for that session.

### 3. Read journey metadata (read-only)

```dart
final creative = response.body.data?.first.creatives?.first;
if (creative != null && creative.isJourneyAd()) {
  creative.journeyDealId;              // the commercial Journey Ad
  creative.journeyInstanceId;          // this journey attempt — constant for the journey
  creative.journeyDefinitionKey;       // the journey definition
  creative.journeyStageId;             // current stage id
  creative.journeyStageKey;            // current stage key, e.g. "pre_ride"
  creative.journeyStageNodeId;         // current node (stage + surface)
  creative.journeySessionId;           // the session id echoed back
  creative.journeyOptStatus;           // JourneyOpt.optIn / optOut / null
  creative.journeyPricingModel;        // e.g. "cpt"
  creative.journeyFallbackBillingMode; // e.g. "bill_per_stage"
  creative.isJourneyCompletion;        // true only on a final_stage completion
  creative.hasCompletionUrl;           // true only on a custom_event deal
}
```

On a normal ad every one of these is `null` (or `false`) — never a crash and never
a default object. `isJourneyAd()` is `true` only when the engine issued a real deal
or instance id.

`creative.metadata.impId` carries the engine's **render-level attribution key**, minted
per served creative and present on every Journey serve (`null` on normal ads). Use it to
reconcile a specific render against reporting; it is not a substitute for the tracking
token, and the SDK derives nothing from it.

> **Do not branch your UI on stage keys or node ids.** They are server-owned
> identifiers that change when a campaign is reconfigured; a UI keyed to
> `"pre_ride"` breaks the day someone renames a stage. Render whatever the creative
> contains. `optStatus` is an open set — an unrecognized value parses to `null`
> (meaning "unknown"), not to a business state.

### 4. Completion — two modes, chosen by the campaign

The two are mutually exclusive per deal. Which one applies is **configured per campaign
in the Ad Manager** by Admoai ad-ops — the engine reads that configuration and applies
it in the ad response; it does not decide it. Both are **additive** to the normal
impression rather than a replacement, so always fire the impression as usual.

**`custom_event` — you must fire it, and it is what bills.**

`creative.tracking.completions` is populated. The completion is recorded **only**
when you fire the beacon. If you never fire it, the advertiser is never charged for
the completion.

> **Do not hard-code the completion key.** The key is **campaign-specific** — it is the
> event name the Admoai ad operator configured for this deal, so it differs between
> campaigns and is not a fixed string you can rely on. Read it from
> `creative.tracking.completions`, which carries exactly one entry when the deal uses
> `custom_event`. Passing a key that is not in that list logs a warning and fires
> **nothing** — no error, no completion, no revenue.

```dart
// Read the key the engine returned; never invent it locally.
final completions = creative.tracking.completions;
if (completions != null && completions.isNotEmpty) {
  sdk.fireCompletion(creative.tracking, key: completions.first.key);
}
```

Fire it **once**, when the action you agreed with the advertiser actually happens —
not on render. Which app action that is, is a commercial decision the SDK cannot tell
you; get it from your Admoai contact before you ship (see
[Before you ship](#before-you-ship)).

Completion is **idempotent server-side**, so firing twice will not double-charge the
advertiser — but still fire once: repeated callbacks add confusing analytics rows and
make debugging harder.

**`final_stage` — there is nothing to fire.**

`creative.isJourneyCompletion == true` and there is **no** completion URL.
Completion was recorded server-side the moment the final stage served. Just fire the
normal impression. Never synthesize or infer a completion locally.

### 5. No-ad is correct behaviour, not a failure

While a journey holds its surfaces, the engine returns **no ad** rather than a
competing brand. That is takeover protection working.

```dart
final decision = response.body.data?.first;
if (decision == null || decision.isNoAd) {
  // Collapse the slot. Render nothing.
}
```

- Treat `creatives: []`, `creatives: null`, and an absent `creatives` **identically**
  — `isNoAd` covers all three. Do not branch on which empty shape came back; the
  reason is server-side only.
- **Do not substitute** another ad on a journey surface — it breaks the takeover you
  sold.
- **Do not immediately retry the same placement in a loop.** Collapse the slot and
  carry on; request again when your app naturally reaches its next ad opportunity. A
  later request may well serve — the answer depends on placement, stage, time and
  campaign state. See [Why a journey can stop serving](#why-a-journey-can-stop-serving).

### 6. Journey ads with video

For `vast_tag` and `vast_xml` delivery, the impression, quartile and click beacons
live **inside the VAST document** and belong to your player. The SDK deliberately
surfaces no VAST-owned video events. If you fire `creative.tracking` *and* let the
player fire the VAST beacons, everything is counted twice.

For `json` delivery the beacons come from `creative.tracking.videoEvents` and are
yours to fire from your player's callbacks.

### Worked example: a multi-screen session

One session id across every screen. Nothing else is required of you.

```dart
// A session begins — the user starts a ride, opens an order, whatever your
// product calls a session. Mint one id and hold it.
final sessionId = 'sess_${DateTime.now().microsecondsSinceEpoch}';
sdk.setSessionId(sessionId);

// Screen 1 — vehicle selection.
var request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'vehicleSelection')
    .setJourneyOpt(JourneyOpt.optIn)
    .build();
var response = await sdk.requestAds(request);
var creative = response.body.data?.first.creatives?.firstOrNull;
if (creative != null) {
  render(creative);
  sdk.fireImpression(creative.tracking);
}

// Screen 2 — during the ride. Same session id (inherited from setSessionId),
// so the engine advances the journey instead of restarting it.
request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'journey')
    .setJourneyOpt(JourneyOpt.optIn)
    .build();
response = await sdk.requestAds(request);

// Screen 3 — ride summary. Still the same session id.
request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'rideSummary')
    .setJourneyOpt(JourneyOpt.optIn)
    .build();
response = await sdk.requestAds(request);
creative = response.body.data?.first.creatives?.firstOrNull;
if (creative != null) {
  sdk.fireImpression(creative.tracking);
  // custom_event deals hand you a beacon; final_stage deals do not.
  if (creative.hasCompletionUrl) {
    sdk.fireCompletion(creative.tracking,
        key: creative.tracking.completions!.first.key);
  }
}

// The session ends — rotate for the next one.
sdk.setSessionId('sess_${DateTime.now().microsecondsSinceEpoch}');
```

### Worked example: honouring a personalisation toggle

Opting out of journeys does **not** mean opting out of ads. Normal ads keep serving.

```dart
final request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'vehicleSelection')
    .setJourneyOpt(
      userSettings.personalisedJourneys ? JourneyOpt.optIn : JourneyOpt.optOut,
    )
    .build();
```

Remember that `optOut` **ends** any active journey rather than pausing it. If the
user turns the setting back on, the engine starts a **new** journey — it cannot
resume the one it closed.

### Common mistakes

| Mistake | Consequence | Do this instead |
|---|---|---|
| A new `sessionId` per screen or per request | The journey restarts at stage 1 forever and never progresses | One id per activity, rotated only when the activity ends |
| Reusing a user id, account id or login as the `sessionId` | Every activity by that user collapses into a single journey | Mint an opaque id per activity |
| No `sessionId` at all | Journeys never activate; the feature is silently off (ordinary ads still serve) | Set it once via `AdMoai.initialize(sessionId: …)` |
| Omitting `journeyOpt` to mean "no journeys" | Permissive — journeys still serve, and an active one continues | Send `JourneyOpt.optOut` explicitly |
| Expecting opt-out to pause a journey | The instance is **closed**; a later opt-in starts a brand-new one | Treat opt-out as terminal |
| Sending `JourneyOpt.optOut`, then omitting `journeyOpt` to re-enable | A stored opt-out persists, so journeys stay off for that session | Send `JourneyOpt.optIn` explicitly to re-consent |
| `apiVersion` set to `2025-01-01` | Journey fields are ignored silently, and completions do not record | Set `2025-11-01` |
| Not firing the `custom_event` completion beacon | The journey never completes and CPT never bills | Fire it once when the agreed action happens |
| Hard-coding the completion key | The key is campaign-specific; a wrong key fires **nothing** and only logs a warning | Read it from `creative.tracking``.completions` |
| Firing a completion on a `final_stage` deal | Nothing to fire; the call is a no-op | Check `isJourneyCompletion` and fire only the impression |
| Firing the completion on render instead of on the action | Completions and CPT revenue are reported for journeys that never delivered the outcome | Fire on the real user action |
| Filling a journey-owned slot with another ad when the journey returns no ad | Breaks the single-brand takeover the advertiser paid for | Collapse the slot |
| Immediately re-requesting the same placement in a loop after a no-ad | Wasted calls; a placement the journey is holding will not free up mid-loop | Collapse, then request again at your next natural ad opportunity |
| Treating a repeated `journeyStageKey` as a bug | One stage can own several surfaces, so it legitimately repeats | Use `journeyStageNodeId` for the no-repeat rule |
| Using journey metadata to drive app logic or layout | Breaks silently the moment someone edits the campaign | Render from `contents` / `template` |
| Rebuilding or appending to a tracking URL | Invalidates the encrypted token; attribution is lost | Fire the string verbatim |
| Firing SDK video events for VAST delivery | Every event counts twice | Let the player's VAST beacons do it |

### Verifying your integration

Two checks catch most integration bugs.

1. **The instance id must stay constant across a session.** Log it on every serve:

   ```dart
   debugPrint('journey instance: ${creative.journeyInstanceId}');
   ```

   If it changes mid-session, your `sessionId` is changing (or the session's
   server-side state expired).

2. **The stage NODE id must never repeat within one instance.**

   ```dart
   debugPrint('stage: ${creative.journeyStageKey}  node: ${creative.journeyStageNodeId}');
   ```

   `journeyStageNodeId` must **never repeat** while the same `journeyInstanceId` is
   active — each node serves at most once per journey. `journeyStageKey` **may**
   repeat, and that is not a bug: one stage can own several surfaces, and the engine
   will serve another unserved node from a stage it already served without advancing.
   The real red flag is `pre_ride` on every screen **with a changing instance id** —
   that means each request is starting a new journey.

### How long a journey stays alive

A journey's server-side progress has an **idle expiry**, configured by the Admoai ad
operator **per journey definition** — not per campaign, and not by your app. It defaults
to **24 hours** and can be set to anything from minutes to days.

Two things follow, and the second surprises people:

- **The clock runs from the last activity, not from the start.** Every serve refreshes it,
  so an active journey does not expire mid-use.
- **After the idle window the journey is gone — even if your `sessionId` never changed.**
  The next request starts a **new** journey at stage 1 with a new `journeyInstanceId`. An
  unchanged `sessionId` is not enough to keep a journey alive.

Pick the window to match how long your activity realistically pauses. *As an example
only:* a delivery product whose orders complete within a couple of hours has no reason to
keep state for a day. Agree the value with your Admoai contact — there is no universally
correct number.

### Why a journey can stop serving

**Frequency capping** decides whether a **new** journey may start. It is set per deal by
Admoai ad-ops, as "X times per Y period". There is **no default — if it is not configured,
no cap applies.** Two properties matter to you:

- It **never interrupts a journey already in progress.** A cap filling up mid-journey
  cannot cut the user off.
- It is scoped per **user + deal**, so it only applies when you send a **user id**.
  Without one, journey frequency capping cannot apply.

**Edge cases — uncommon, but they explain a journey that stops mid-session.** An active
journey can end early if the deal's **budget** runs out, its **pacing** limit is reached,
an **event cap** is hit, or it falls outside its **parting** window (the times of day and
days of week the campaign is allowed to serve). Add the idle expiry above, a **mandatory
stage** with nothing servable on the requested placement, and an explicit **opt-out**, and
you have the full list.

Your app's response is identical in every case: collapse the slot and carry on. The
distinction only matters when someone asks ad-ops why delivery stopped.

### How your integration shows up in reporting

Journey reporting is computed from the events your app fires and the session boundaries
you chose, so these numbers are only as good as the integration. What a publisher and an
advertiser will be looking at:

| Metric | What it is | What your app affects |
|---|---|---|
| **Journeys started** | How many journeys began | Your session boundaries. A `sessionId` per screen inflates this; one per login collapses many activities into one. |
| **Completions** | Journeys that reached the finish | Firing the completion beacon on `custom_event` deals. Ad-ops chooses which stages must be served for a journey to count as finished — any combination — and that is reconciled against billing. |
| **Avg duration** | Average time between a journey's first and last event | Whether the journey actually progresses. A restarting journey reports many short ones instead of one real one. |
| **Avg attention time** | Estimated time the ad was on screen: average duration × an attention percentage set on the **journey definition** | Same as duration. This is **estimated from configuration, not measured viewability** — it is not Open Measurement and never affects billing. |
| **CTR** | Clicks ÷ impressions, counted per event | Firing impressions and clicks. |
| **Journey CTR** | Journeys clicked at least once ÷ journeys started | Each journey counts **once** however many times it was clicked, and completion is irrelevant. It reads **higher** than CTR because a journey spans several placements — that is expected, not a bug. |

### Before you ship

**Get these from your Admoai contact.** Guessing any of them produces an integration that
looks fine and reports wrongly:

| What | Why you need it |
|---|---|
| Placement keys owned by the journey | Which of your surfaces participate |
| The billable app action | Which real user action fires completion |
| Completion mode (`custom_event` or `final_stage`) | Whether you fire anything at all |
| Idle expiry for the definition | How long a paused activity survives |
| Video delivery mode (JSON or VAST) | Who owns the video beacons |
| Whether a user id is expected | Frequency capping needs one |

**Then check your own integration:**

- [ ] `apiVersion: '2025-11-01'` is set.
- [ ] One `sessionId` per **activity** (see [What a session actually is](#what-a-session-actually-is)), not per screen and not per login.
- [ ] `journeyInstanceId` is constant across one activity; `journeyStageNodeId` never repeats.
- [ ] Completion key is read from `creative.tracking.completions`, never hard-coded.
- [ ] Completion fires **once**, on the agreed action — not on render.
- [ ] Normal impression still fires on journey serves.
- [ ] A journey no-ad collapses the slot; no substitute ad, no retry loop.
- [ ] Consent toggle sends an explicit `JourneyOpt.optIn` to re-enable, not an omitted field.
- [ ] Nothing fires automatically; VAST beacons left to the player.
- [ ] UI renders from `contents` / `template`, never from journey metadata.

### Glossary

For product and ops readers.

| Term | Meaning |
|---|---|
| **Journey** | One advertiser's multi-screen experience across a single user activity. |
| **Journey definition** | The reusable template: ordered stages, and the idle-expiry setting. |
| **Journey deal** | A campaign bought against a definition: pricing, budget, caps, flight dates. |
| **Instance** (`journeyInstanceId`) | One concrete run of a deal for one session. The unit reporting and billing reconcile on. |
| **Stage** | One ordered step of a journey. May own several surfaces. |
| **Stage node** | One placement + template within a stage. Serves at most once per instance. |
| **Takeover protection** | Suppression of competing ads on placements a journey owns. |
| **CPT** | Cost per trip — the advertiser pays once per journey, not per impression. |
| **Completion** | The moment the journey is considered fulfilled; what CPT bills on. |
| **Parting** | The times of day / days of week a campaign may serve. |
| **Pacing** | Spreading delivery over the flight instead of spending at once. |

### Questions publishers ask

**We do not implement `sessionId` at all. Can we still request ads?**
Yes. Everything works exactly as before — only Journey Ads are ineligible. Journeys never
activate, ordinary ads keep serving. It is a valid, safe default.

**Is `apiVersion` only about Journey Ads?**
No. `2025-11-01` also gates video ads, the format filter, mid-flight campaign changes and
Open Measurement support. Journey Ads are one of several reasons to set it — set it unless
you have a specific reason not to.

**Two users share a device. Same `sessionId`?**
No. A session is one activity by one user. On account switch, rotate it.

**The app was killed mid-activity. Reuse the id or rotate?**
Reuse it if the activity is still the same one — that is the whole point of it being yours
to persist. Rotate only when the activity itself ends.

**Our `sessionId` never changed, but the journey restarted at stage 1. Why?**
Almost certainly the idle expiry — see
[How long a journey stays alive](#how-long-a-journey-stays-alive).

**How do we tell the completion beacon apart from our own template custom events?**
They are separate lists. Your template's events are in `tracking.custom` and unchanged.
The journey completion beacon is the single entry in `tracking.completions`, fired with
`fireCompletion`.

**We fired the completion twice. Did we double-charge the advertiser?**
No — completion is idempotent server-side. Still fire once; duplicates only clutter
analytics.

**We never fire it. What happens?**
On a `custom_event` deal the journey never completes and **CPT revenue is never recorded**.
Nothing errors. This is the most expensive mistake on this page.

**The user opted out, then we stopped sending `journeyOpt`. Why no journeys?**
A stored opt-out is remembered and an omitted field does not clear it. Send an explicit
`JourneyOpt.optIn`.

**A journey stopped serving mid-session and we never opted out.**
See [Why a journey can stop serving](#why-a-journey-can-stop-serving).

<!-- MIRRORED SECTION END -->

---

## Sponsored Pin Locations

An advertiser buys a **format**, not a template: a Sponsored Pin Location campaign promotes real
places — their shops, branches, pickup points — as pins on your map.

Those places are **Advertiser Locations**: an inventory the advertiser maintains in the Ad
Manager, each with a name, coordinates, an optional address and an optional destination URL. They
group them into **Location Sets** ("all airport counters", "stores open past 10pm") and attach a
selection to a campaign as its **Distance Targeting**.

Two halves make it work, and they belong to different people:

- the **advertiser** says *which places* — their Locations, in the Ad Manager;
- **you** say *where to look and how far* — the distance search, on the request.

That is why the Ad Manager has no radius or bounds control anywhere. The campaign cannot know
where your user is looking; only your request does.

### Why your integration matters commercially

A Sponsored Pin campaign is bought on the promise that a real person saw a real shop near them.
Three parts of that promise live in your code and nowhere else:

- **Whether a pin is on screen.** We cannot see your map. If you report a view for every pin you
  drew, the advertiser pays attention to numbers that describe nothing.
- **Which pin the user chose.** Attribution is per location, so "someone clicked" is worth far
  less than "someone clicked *Providencia*".
- **Whether an action was a look or a decision.** A tap that opens a card is free. A click that
  opens the shop is billable. Confusing them bills the advertiser for curiosity.

Get those three right and the campaign reports honestly. Get them wrong and the numbers are
confidently false, which is worse than missing.

### What the SDK does, and never does

| The SDK does | The SDK never does |
|---|---|
| Send your distance search and validate it before the network call | Render a map, a pin, a cluster or a card |
| Give you typed, tolerant access to the places that came back | Decide whether a pin is visible |
| Fire the beacon you ask it to, exactly once per call | Fire anything because a response was parsed |
| Resolve nothing about the destination — the server already did | Re-derive a pin's click URL from the creative |

**Rendering is yours.** Deliberately: you know your map, your clustering, your sheets and your
scroll position, and we do not. The whole measurement contract rests on that honesty.

### Before anything else: the API version

```dart
final sdk = await AdMoai.initialize(
  config: SDKConfig(
    baseUrl: 'https://api.admoai.com',
    apiVersion: '2025-11-01',   // REQUIRED — see below
  ),
);
```

**On `2025-01-01`, no pins come back at all.** The decision API is versioned by header, and
`2025-01-01` has no concept of Matched Points: the response is a perfectly ordinary, perfectly
empty-of-pins ad — no error, no warning. If `matchedPoints` is always empty, check this first. A
request with no `apiVersion` gets the engine's default version, `2025-11-01` from 4 January 2027
(see [API version](#api-version)).

### Asking for pins

Dart has no method overloading, so the two shapes are two named constructors — `Distance.radius` and `Distance.bounds` — passed to one `setDistanceTargeting`. The effect is the same one iOS and Android get from overloads: a call naming both a radius and a rectangle, or neither, cannot be written.

**A radius**, when you have a point and a sensible distance — a user's location, a searched
address:

```dart
final request = (sdk.createRequestBuilder()..addPlacement(key: 'map'))
    .setDistanceTargeting(Distance.radius(
      latitude: viewer.latitude,
      longitude: viewer.longitude,
      radiusMeters: 8000,        // metres
    ))
    .build();
```

**Bounds**, when the user is looking at a region — the natural call for a map that pans and
zooms, because it matches what is actually on screen:

```dart
final visible = await mapController.getVisibleRegion();
final centre = await mapController.getLatLng(const ScreenCoordinate(x: 0, y: 0));

final request = (sdk.createRequestBuilder()..addPlacement(key: 'map'))
    .setDistanceTargeting(Distance.bounds(
      latitude: centre.latitude,
      longitude: centre.longitude,
      bounds: DistanceBounds(
        north: visible.northeast.latitude, south: visible.southwest.latitude,
        east: visible.northeast.longitude, west: visible.southwest.longitude,
      ),
    ))
    .build();
```

The origin stays required for a bounds search. "Nearest first" needs somewhere to measure from,
and the centre of the viewport is not necessarily where the user is.

**`limit`** is optional and **narrows** the campaign's own cap — it can never widen it. The
advertiser sets a maximum (20 by default); your limit asks for no more than N of those. Omit it to
take as many as the campaign allows:

```dart
Distance.radius(latitude: lat, longitude: lng, radiusMeters: 5000, limit: 10)
```

`clearDistanceTargeting()` removes the search and leaves every other targeting axis alone.

**A Sponsored Pin campaign does not serve without a distance search — at all.** Not "serves with
no pins": the response carries no ad. A publisher who asked no spatial question has no map, and
rendering the creative with an empty pin list would bill for something nobody can act on, so the
campaign is dropped from the auction. The practical consequence: only request the Sponsored Pin
placement from a surface that can send a search. Asking for it from a screen with no map looks
exactly like a fill problem and is not one.

### What the SDK checks, and what the server decides

Checked locally, before any network call, because they are mistakes no round trip should be spent
on — each throws `ArgumentError`:

- latitude in [-90, 90], longitude in [-180, 180];
- a radius greater than zero;
- bounds with north above south and west below east (a rectangle crossing the antimeridian is
  refused in this version);
- a limit greater than zero.

**Not** checked locally, on purpose:

- **The radius and diagonal ceilings** (50 km and 100 km today). They are server policy. An SDK
  that hard-codes them ships a client that refuses what a newer engine would accept, and every
  publisher would need an app release to benefit from a raised limit. The server's error is the
  authority.
- **Whether any pins will match.** That is the question the request exists to ask.

### `distance` is not `setLocationTargeting`

The one thing every integrator asks. They look alike on the wire and are completely different
questions:

| | what it answers | what it affects |
|---|---|---|
| `setLocationTargeting` | where is the **viewer**? | whether a campaign is eligible to serve at all |
| `distance` | where am **I looking**, and how far? | which of an eligible campaign's places come back |

They compose, and neither implies the other. A Sponsored Pin request often sends both: one says
the user is in Santiago, the other says show me what is within 8 km of this corner.

### Reading the pins

```dart
final response = await sdk.requestAds(request);

for (final decision in response.body.data ?? const <Decision>[]) {
  final creative = decision.creatives?.firstOrNull;
  if (creative == null) continue;

  for (final point in creative.matchedPoints) {
    markers.add(Marker(
      markerId: MarkerId(point.id),
      position: LatLng(point.latitude, point.longitude),
      infoWindow: InfoWindow(title: point.name, snippet: point.address), // may be null
    ));
  }
}
```

| field | type | notes |
|---|---|---|
| `id` | String | the Advertiser Location's public id — the unit of attribution |
| `name` | String | the shop's name, as the advertiser maintains it |
| `address` | String? | null when the location has none |
| `latitude`, `longitude` | Double | where to draw it |
| `distance` | Int | **metres** from the point you searched around |
| `clickUrl` | String? | where this pin goes — already resolved, see below |
| `tracking` | object? | this point's own beacons |

Points come back **nearest first**. They hang off the creative, so with several winning ads each
creative keeps its own — there is no flat list to confuse.

A creative that is not a Sponsored Pin creative returns an empty list, never an error. Code that
does not know about pins keeps working unchanged: the points ride inside `contents` as one more
entry, and every version of this SDK has tolerated entries it does not recognise.

The marker image is not on the points. `pinImage` is a content key of the creative, and you read it
like any other key: `creative.contents.getContent('pinImage')?.value`. Every pin of that creative
uses the same image.

### The click URL is already decided

`point.clickUrl` is the answer. The server has already applied the precedence — the location's own
URL, unless the campaign deliberately overrides every pin with the creative's default.

**Do not fall back to the creative's URL when it is null.** This is the single most likely place
for a well-meaning integration to go wrong, because the creative also has a URL and it is right
there. A pin with no destination is a pin you render and do not make tappable-through. Falling
back silently defeats a campaign that points each shop at its own page, and the bug surfaces
months later as "our clicks all go to the homepage".

### The three events, and what each one costs

| call | fires when | cost |
|---|---|---|
| `fireImpression(creative.tracking)` | the creative is on screen — **once**, however many pins it shows | the campaign's **CPM** |
| `trackPointView(point)` | that specific pin became visible to the user | free |
| `trackPointTap(point)` | the user tapped that marker | free |
| `trackPointClick(point)` | the user activated that pin's destination | the campaign's **CPC** |

Three consequences worth stating plainly:

1. **A screenful of pins is one impression.** Five pins is one impression and five views. Pin views
   are in addition to the impression, never summed into it.
2. **A tap is not a click.** Opening your detail card is a tap and nothing more.
3. **`trackPointClick` replaces `fireClick` for that action.** Never both — both would count and
   charge the same click twice.

Nothing in the SDK encodes a price. The cost rides inside the signed token the server minted, so
a pricing change never needs an app release.

### Worked example 1 — a map screen, end to end

Ask, render, then report only what was genuinely seen:

```dart
class SponsoredPinMap extends StatefulWidget {
  @override
  State<SponsoredPinMap> createState() => _SponsoredPinMapState();
}

class _SponsoredPinMapState extends State<SponsoredPinMap> {
  final Map<String, MatchedPoint> _pins = {};   // marker id -> point
  Creative? _creative;
  bool _reportedImpression = false;

  // 1. ASK. One request per meaningful map move, not per frame.
  Future<void> _loadPins(LatLng centre) async {
    final request = (sdk.createRequestBuilder()..addPlacement(key: 'map'))
        .setDistanceTargeting(Distance.radius(
          latitude: centre.latitude, longitude: centre.longitude, radiusMeters: 8000,
        ))
        .build();

    final response = await sdk.requestAds(request);
    final creative = response.body.data?.firstOrNull?.creatives?.firstOrNull;
    if (creative == null) {
      setState(_clearPins);     // no ad: show no sponsored pins at all
      return;
    }

    setState(() {
      _creative = creative;
      _reportedImpression = false;

      // 2. RENDER. Entirely your code — the SDK draws nothing.
      _clearPins();
      for (final point in creative.matchedPoints) {
        _pins[point.id] = point;
        _markers.add(_markerFor(point));
      }
    });
  }

  // 3. REPORT what the user actually saw, never what you merely drew.
  Future<void> _onCameraIdle() async {
    final creative = _creative;
    if (creative == null) return;

    // The creative's own impression: ONCE per served creative, however many pins it shows.
    if (!_reportedImpression) {
      sdk.fireImpression(creative.tracking);
      _reportedImpression = true;
    }

    // One view per pin that is genuinely on screen. Pins already reported for this
    // response send nothing, so there is no "already seen" set to keep.
    final bounds = await _controller.getVisibleRegion();
    final nowVisible = _pins.values.where((p) => _within(bounds, p)).toList();

    sdk.trackPointViews(nowVisible);
  }
}
```

The three numbered comments are the whole contract. Note what is missing: nothing fires when the
response arrives, and nothing fires when a marker is added.

### Worked example 2 — a detail card, and the one expensive mistake

```dart
// The user taps a marker and your detail sheet slides up.
void _onMarkerTapped(MatchedPoint point) {
  sdk.trackPointTap(point);       // FREE. The sheet opening is not a click.
  showModalBottomSheet(context: context, builder: (_) => _DetailSheet(point: point));
}

// The user taps "Order now" inside that sheet.
Future<void> _onDetailCtaPressed(MatchedPoint point) async {
  sdk.trackPointClick(point);     // BILLABLE at the campaign's CPC.

  // Do NOT also call sdk.fireClick(...) — that would charge the click twice.
  final url = point.clickUrl;
  if (url != null) await launchUrlString(url);
}
```

If your marker navigates straight to the destination with no card in between, that is a
`trackPointClick` — and a `trackPointTap` beside it if you want the interaction counted, which
remains free.

### Reporting a screenful at once

A map that draws twenty pins reports twenty views. The bulk call saves you the loop:

```dart
sdk.trackPointViews(nowVisiblePoints);
```

Call it on every render with whatever is on screen. **Each pin is reported once per decision
response**: re-rendering the same response — a zoom, a pan, a cluster expanding — sends nothing for
pins already reported, and only the newly visible ones fire. A new response returning the same
location is a new view and is reported again. `trackPointView` follows the same rule. The SDK
remembers the last 500 view URLs (ten full responses); a view that failed to send is not retried.
Taps and clicks are never de-duplicated: two taps are two taps.

There is deliberately no bulk tap and no bulk click. Each of those is one user gesture, so a
plural form could only report something that did not happen.

### Journey Ads

Identical. A Journey screen whose creative is a Sponsored Pin creative exposes `matchedPoints` the
same way and takes the same three calls. A returned Matched Point is not a Journey stage
impression — the stage's own impression event is, exactly as for every other screen type.

### Common mistakes

| Mistake | Consequence | Do this instead |
|---|---|---|
| `apiVersion` set to `2025-01-01` | No pins ever come back; the response looks like an ordinary ad | Set `2025-11-01` |
| Reporting a view when the response arrives | Views for pins nobody saw; the advertiser's numbers describe nothing | Report from your map's visibility signal |
| Reporting a view when a marker is added | Same, including pins inside a collapsed cluster or off screen | Check the pin is genuinely on screen |
| Re-reporting a view on every camera idle | One render inflates to dozens of views | Keep a per-render set of already-reported ids |
| `trackPointClick` when a card opens | The advertiser is charged CPC for someone who only looked | `trackPointTap` for the card, `trackPointClick` for the destination |
| `trackPointClick` **and** `fireClick` for one action | The click is counted and charged twice | Fire only `trackPointClick` |
| Firing the creative impression once per pin | A five-pin render bills five impressions instead of one | Fire it once per served creative |
| Falling back to the creative's URL when `clickUrl` is null | Silently defeats per-location destinations | Treat null as "this pin has no destination" |
| Re-deriving or rebuilding a tracking URL | Invalidates the signed token; the event is lost | Fire it verbatim |
| Hard-coding 50 km or 100 km in your app | You refuse searches a newer server would accept | Let the server answer |
| Sending a new request on every camera frame | Hammers the API and churns pins under the user | One request per settled map move |
| Treating an empty `matchedPoints` as an error | Normal: no campaign matched that search | Render no sponsored pins |
| Requesting the placement without a distance search | **No ad at all**, which reads as a fill problem | Only request it where you can send a search |
| Using `distance` to decide whether the user is in a region | Wrong tool; it does not gate eligibility | Use `setLocationTargeting` |

### Two self-checks that catch most integration bugs

**1. Your view count should exceed your impression count, and never equal it by accident.**

```dart
// Self-check 1 — print what you are about to report.
debugPrint('impression: 1, views: ${nowVisible.length}, '
    'pins drawn: ${creative.matchedPoints.length}');
```

One served creative showing five visible pins should print one impression and five views. If
impressions and views are always equal, you are reporting one view per creative rather than per
pin. If views equal the number of pins *drawn* rather than *seen*, your visibility check is not
doing anything.

**2. Open a card, close it, and check nothing was charged.**

Tap a marker, let the card open, close it without touching the CTA. Exactly one `pin_tap` should
have been reported and zero clicks. If a click appears, `trackPointClick` is wired to the card
instead of the destination — the one mistake in this API that costs the advertiser money.

### How your integration shows up in reporting

The advertiser sees, per location: pin views, pin taps, clicks, and the rates between them. A
location they attached but that never matched shows a row of zeros with a dash for its rates —
deliberately, because "never seen" and "seen and ignored" are different facts and only one of them
is a reason to drop a shop.

A location the campaign later stops targeting keeps its history and is labelled as no longer
targeted. Dropping a shop does not erase what it earned.

### Before you ship

- `apiVersion` is `2025-11-01`.
- Your distance search is sent on the placement the campaign is booked against.
- Pins render from `matchedPoints`, and the screen renders nothing sponsored when it is empty.
- A view is reported from real visibility, once per pin per render.
- The creative impression is fired once per served creative.
- Tap and click are wired to different gestures, and the click is not doubled with `fireClick`.
- `clickUrl` is used verbatim, and a null one is handled.
- A no-ad response leaves no sponsored pins on the map.

### Glossary

| term | meaning |
|---|---|
| **Advertiser Location** | One real place in the advertiser's inventory. The unit of attribution. |
| **Location Set** | A named group of Advertiser Locations, attached to campaigns as a unit. |
| **Distance Targeting** | The campaign's attached selection of Locations and Sets. Set by the advertiser, not by you. |
| **Matched Point** | One Advertiser Location that answered *your* distance search, with its distance and beacons. |
| **Max matched points** | The campaign's own cap on how many points it will return. Your `limit` narrows it. |
| **pin view** | One Advertiser Location seen by the user inside one served creative. Free. |
| **pin tap** | The user tapped that marker. Free. |
| **click** | The user activated the destination. Billable, attributed to that location. |

### Questions publishers ask

**Do I have to use a map?** No. Pins are places with coordinates, a name and a distance; a sorted
list of nearby shops is a perfectly good rendering. The measurement rules do not change — a row
the user scrolled past is a view, a row they never reached is not.

**How often should I request?** When the map settles, not while it moves. Each request is a fresh
decision; churning them changes the pins under the user and spends quota for nothing.

**What if the user denies location permission?** Send the centre of whatever region you are
showing. The search is about where you are looking, not where the user is — only `setLocationTargeting`
carries that claim.

**Can I filter or re-sort the points?** Render fewer if you must, and report views only for the
ones you actually showed. Do not re-sort by your own idea of relevance and call the result
"nearest"; `distance` is there if you want to show it.

**Why is `matchedPoints` empty when I can see the campaign is live?** In order of likelihood:
`apiVersion` is not `2025-11-01`; the search is centred somewhere the advertiser has no locations;
the radius is too small; or the placement you asked for is not the one the campaign is booked
against.

**And why did I get no ad at all?** If you sent no distance search, that is the expected answer
rather than a fill problem — see above. Otherwise it is an ordinary no-fill: no campaign was
eligible for that placement.

**Does any of this fan out third-party trackers?** No. Third-party trackers stay at the creative
level and are not duplicated per pin.

## Lead Generation forms

A Lead Generation ad is a **native creative that your app renders**. When the viewer taps it, a
form hosted by Admoai opens inside a secure web view that the SDK owns. The form handles its own
stages, validation, submission and confirmation. Your app never sees what the viewer typed and
never writes a JavaScript bridge. Your app:

- draws the creative;
- fires the creative's impression and its one click;
- places the form view;
- says when the form is on screen;
- closes the form when asked;
- opens two links (the privacy policy and, after a submission, the advertiser's website).

The same section exists, with the same headings in the same order, in the iOS and Android SDK
READMEs. Behaviour is the same in all three; differences are named where they exist.

### What it is and what you need

| Need | Value |
|---|---|
| Package | `admoai: ^0.9.0` in `pubspec.yaml` (0.9.0 is the first version with Lead Generation forms) |
| Import | `import 'package:admoai/admoai.dart';` |
| API version | `SDKConfig(apiVersion: '2025-11-01')`, or later. On `2025-01-01` the engine serves no Lead Generation ads, and the SDK logs a warning when you opt in without one or with an older one |
| Flutter / Dart | Flutter 3.27 or later, Dart 3.6 or later |
| iOS | iOS 14 or later. The pod declares `platform :ios, '14.0'`: set `platform :ios, '14.0'` (or later) in your `ios/Podfile` and the Runner target's deployment target (`IPHONEOS_DEPLOYMENT_TARGET`) to 14.0 or later |
| Android | `minSdk 21`, `compileSdk 35`. The SDK adds `androidx.webkit:webkit:1.12.1` |
| Android network | Your release `AndroidManifest.xml` must declare `<uses-permission android:name="android.permission.INTERNET"/>`. Flutter's template adds it only to the debug and profile manifests |
| Device | Support is declared only on a device that can host the form: an Android WebView with web message listeners, or iOS 14. Other devices are never served a form they cannot open |
| Links | A way to open a URL outside the form, for example [`url_launcher`](https://pub.dev/packages/url_launcher) in your own `pubspec.yaml`. It is your dependency, not the SDK's |

<a id="lead-generation-quick-start"></a>

### Quick start

One complete integration: it opts in with prefill, requests an ad, renders it, prewarms the form,
handles the tap, shows a loading UI, reacts to every state, closes the form on every path and opens
the links. `presentation` chooses full screen (a route; the form draws its own close button) or
inline (inside your card; your card draws the close button). It compiles as written.

```dart
import 'dart:async';

import 'package:admoai/admoai.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// 1. What your app already knows about the signed-in user, kept in memory.
class Profile {
  const Profile({required this.fullName, required this.email});
  final String fullName;
  final String email;
}

/// 2. The provider: which Standard keys you can fill, and their values on demand.
class ProfileValues implements LeadFormValueProvider {
  ProfileValues(this.currentProfile);

  /// The signed-in user's profile, or null when nobody is signed in.
  final Profile? Function() currentProfile;

  @override
  Set<StandardAttributeKey> get availableKeys => currentProfile() == null
      ? const <StandardAttributeKey>{}
      : const {StandardAttributeKey.fullName, StandardAttributeKey.email};

  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
      Set<StandardAttributeKey> keys) async {
    final profile = currentProfile();
    if (profile == null) return const {};
    return {
      if (keys.contains(StandardAttributeKey.fullName))
        StandardAttributeKey.fullName: profile.fullName,
      if (keys.contains(StandardAttributeKey.email))
        StandardAttributeKey.email: profile.email,
    };
  }
}

/// 3. Start the SDK once, opt in, and request an ad.
Future<AdMoai> startSdk(Profile? Function() currentProfile) async {
  final sdk = await AdMoai.initialize(
    config: SDKConfig(
      baseUrl: 'https://your-decision-engine.example.com',
      apiVersion: '2025-11-01', // Lead Generation needs 2025-11-01 or later
    ),
  );
  sdk.enableInteractiveExperiences(ProfileValues(currentProfile));
  return sdk;
}

Future<Creative?> requestLeadAd(AdMoai sdk, String placement) async {
  final request = sdk.createRequestBuilder().addPlacement(key: placement).build();
  final response = await sdk.requestAds(request);
  final decision = response.body.data?.firstOrNull;
  if (decision == null || decision.isNoAd) return null;
  return decision.creatives?.firstOrNull;
}

/// 4. The ad: your own native card. A Lead Generation creative opens its form on
/// tap, inline (inside the card) or full screen (a route).
class LeadAd extends StatefulWidget {
  const LeadAd({
    super.key,
    required this.sdk,
    required this.creative,
    this.presentation = LeadFormPresentation.fullScreen,
    this.inViewport = true,
    required this.onFinished,
  });

  final AdMoai sdk;
  final Creative creative;
  final LeadFormPresentation presentation;

  /// Inline in a scrolling list: whether this card is in the viewport, from
  /// your own visibility detector. A kept-alive card scrolled away is still
  /// mounted; while this is false its form takes no Back and is not shown.
  final bool inViewport;

  /// Called when this ad must leave the screen: the form closed, expired, failed
  /// for good, or the SDK closed it. Remove the ad or request a new one; never
  /// open the same creative again.
  final VoidCallback onFinished;

  @override
  State<LeadAd> createState() => _LeadAdState();
}

class _LeadAdState extends State<LeadAd>
    with AutomaticKeepAliveClientMixin
    implements LeadFormHost {
  /// The impression fires once per served creative, even when a lazy list
  /// builds this card again as it scrolls back.
  static final Expando<bool> _impressed = Expando<bool>();

  LeadFormController? _controller;
  bool _formShown = false; // inline: the card is expanded
  Route<void>? _route; // full screen: this ad's own form route
  NavigatorState? _navigator;

  // An opened inline form stays alive while its card scrolls out of a lazy
  // list, so the viewer's answers survive. Or keep the controller above the list.
  @override
  bool get wantKeepAlive => _formShown;

  @override
  void initState() {
    super.initState();
    _start();
  }

  // Flutter reuses this State when the parent passes another creative: the old
  // controller belongs to the old creative, so release it and start again.
  @override
  void didUpdateWidget(LeadAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creative != widget.creative ||
        oldWidget.sdk != widget.sdk ||
        oldWidget.presentation != widget.presentation) {
      _release();
      _start();
    }
  }

  void _start() {
    // Null when the app did not opt in, the device cannot host the form, or the
    // creative carries no usable form: do not show the creative, a tap would
    // lead nowhere (build() draws nothing and no impression fires).
    final controller = widget.sdk.createLeadFormController(
      widget.creative,
      presentation: widget.presentation,
      host: this,
    );
    _controller = controller;
    controller?.state.addListener(_onState);
    unawaited(controller?.prepare()); // optional prewarm: the tap opens faster
    if (controller == null) return;
    final creative = widget.creative;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _impressed[creative] == true) return;
      _impressed[creative] = true;
      widget.sdk.fireImpression(creative.tracking);
    });
    _onState(); // a creative already expired ends after this frame
  }

  /// States that end this ad: close what is shown and let the ad go. Never
  /// while Flutter builds (this runs from initState and didUpdateWidget too):
  /// after the frame, and only for the controller that reached that state.
  void _onState() {
    final controller = _controller;
    final state = controller?.state.value;
    final ended = state is LeadFormExpired ||
        state is LeadFormDisposed ||
        (state is LeadFormFailed && !state.retryable);
    if (!ended) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && identical(_controller, controller)) _finish();
      })
      ..ensureVisualUpdate(); // a frame comes even when nothing else changed
  }

  void _onTap() {
    final controller = _controller;
    if (controller == null || _formShown || _route != null) return;
    // Open first, then read the state: fire the click only if a form will open.
    unawaited(controller.open());
    final state = controller.state.value;
    if (state is LeadFormExpired ||
        state is LeadFormDisposed ||
        (state is LeadFormFailed && !state.retryable)) {
      return; // _onState finishes the ad
    }
    widget.sdk.fireClick(widget.creative.tracking); // once per tap; the SDK never does
    if (widget.presentation == LeadFormPresentation.inline) {
      setState(() => _formShown = true);
      updateKeepAlive();
      return;
    }
    final navigator = Navigator.of(context);
    final route = MaterialPageRoute<void>(
        builder: (_) => LeadFormScreen(controller: controller, onClose: _finish));
    _navigator = navigator;
    _route = route;
    unawaited(navigator.push(route).then((_) {
      // Popped by the form's close button, the system back or a swipe. A route
      // this ad already closed, or one of a replaced controller, does nothing.
      if (!identical(_route, route)) return;
      _route = null;
      _finish();
    }));
  }

  // The form asks to close: its close button (full screen), "Not now", the end
  // of the flow, or Back on its first stage.
  @override
  void onRequestClose(LeadFormController controller) => _finish();

  // The privacy policy, or the advertiser's website after a submission. Open it
  // outside the form, exactly as given.
  @override
  void onOpenExternalLink(
      LeadFormController controller, LeadFormLinkPurpose purpose, Uri url) {
    unawaited(launchUrl(url, mode: LaunchMode.externalApplication));
  }

  /// Closes the form, releases the controller and lets the ad go. Safe to repeat.
  void _finish() {
    if (_controller == null) return;
    _release();
    if (mounted) {
      setState(() {});
      updateKeepAlive();
    }
    widget.onFinished();
  }

  /// Closes what is shown, this ad's own route included, and disposes the
  /// controller.
  void _release() {
    final controller = _controller;
    _controller = null;
    _formShown = false;
    final route = _route;
    final navigator = _navigator;
    _route = null;
    if (route != null && navigator != null) {
      // Only this ad's route, whatever is on top; after the frame, because this
      // can run while Flutter builds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) navigator.removeRoute(route);
      });
    }
    if (controller == null) return;
    controller.state.removeListener(_onState);
    // Not during build or teardown: release it right after.
    scheduleMicrotask(() {
      controller.setVisible(false);
      unawaited(controller.dispose());
    });
  }

  @override
  void dispose() {
    _release(); // also closes an open full-screen form
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // keeps an opened inline card alive
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return Card(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          // Your template's content keys; `headline` is an example.
          title: Text(
              '${widget.creative.contents.getContent('headline')?.value ?? ''}'),
          onTap: _onTap,
          trailing: _formShown
              ? LeadFormCloseButton(controller: controller, onClose: _finish)
              : null,
        ),
        if (_formShown)
          SizedBox(
            height: 480,
            child: LeadFormFrame(
              controller: controller,
              onClose: _finish,
              inViewport: widget.inViewport,
              // In a scrolling list, a drag on the form scrolls the form.
              gestureRecognizers: {
                Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)
              },
            ),
          ),
      ]),
    );
  }
}

/// 5. Full screen: a route with the form. Once visible, the form draws its own
/// close button; until then, your loading UI offers Close.
class LeadFormScreen extends StatelessWidget {
  const LeadFormScreen(
      {super.key, required this.controller, required this.onClose});
  final LeadFormController controller;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Scaffold(
        // The Scaffold resizes for the keyboard; SafeArea keeps the notch clear.
        body: SafeArea(
            child: LeadFormFrame(controller: controller, onClose: onClose)),
      );
}

/// 6. The form view, always mounted, with your own loading UI laid over it
/// until the form is visible (never hide the view itself), a retry for a
/// retryable failure, and Close in every state. Tells the controller when it
/// is on screen.
class LeadFormFrame extends StatefulWidget {
  const LeadFormFrame({
    super.key,
    required this.controller,
    required this.onClose,
    this.inViewport = true,
    this.gestureRecognizers = const <Factory<OneSequenceGestureRecognizer>>{},
  });
  final LeadFormController controller;
  final VoidCallback onClose;
  final bool inViewport;
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;

  @override
  State<LeadFormFrame> createState() => _LeadFormFrameState();
}

class _LeadFormFrameState extends State<LeadFormFrame> {
  late final AppLifecycleListener _lifecycle;
  bool _routeOnTop = true;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      // As the SDK counts it: inactive (a system dialog, an unfocused window) is
      // still the foreground; hidden and paused are not.
      _appResumed = state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
      // Directly: no frame comes once the app is hidden, and this never runs
      // during a build.
      _send();
    });
  }

  // Runs again whenever another route covers this one or uncovers it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeOnTop = ModalRoute.of(context)?.isCurrent ?? true;
    _report();
  }

  // Your card scrolled into or out of the viewport.
  @override
  void didUpdateWidget(LeadFormFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inViewport != widget.inViewport) _report();
  }

  /// Visible means: mounted, its route on top, in the viewport, the app in the
  /// foreground. The one place that reports it. The form shows itself once it
  /// is ready, under your loading UI until then.
  void _send() {
    if (mounted) {
      widget.controller
          .setVisible(_routeOnTop && widget.inViewport && _appResumed);
    }
  }

  /// From a build: report after the frame, never during it.
  void _report() => WidgetsBinding.instance.addPostFrameCallback((_) => _send());

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.controller.setVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        LeadFormView(
          controller: widget.controller,
          gestureRecognizers: widget.gestureRecognizers,
        ),
        ValueListenableBuilder<LeadFormState>(
          valueListenable: widget.controller.state,
          builder: (context, state, _) => switch (state) {
            LeadFormVisible() ||
            LeadFormSubmitting() ||
            LeadFormSubmitted() =>
              const SizedBox.shrink(), // the form is on screen: nothing on top
            LeadFormFailed(retryable: true) => ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    TextButton(
                      onPressed: () => unawaited(widget.controller.retry()),
                      child: const Text('Try again'),
                    ),
                    TextButton(
                        onPressed: widget.onClose, child: const Text('Close')),
                  ]),
                ),
              ),
            // Idle, Preparing, Prepared, Activating, ReadyToShow; Expired,
            // Disposed and final failures close the form through _onState.
            _ => ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    TextButton(
                        onPressed: widget.onClose, child: const Text('Close')),
                  ]),
                ),
              ),
          },
        ),
      ]);
}

/// 7. Inline only: your card's own close control. Hidden while a submission is
/// in progress, so the form is never closed under the viewer's send.
class LeadFormCloseButton extends StatelessWidget {
  const LeadFormCloseButton(
      {super.key, required this.controller, required this.onClose});
  final LeadFormController controller;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<LeadFormState>(
        valueListenable: controller.state,
        builder: (context, state, _) => state is LeadFormSubmitting
            ? const SizedBox.shrink()
            : IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Close',
                onPressed: onClose,
              ),
      );
}
```

The steps below explain each part.

### Step 1: declare support in the ad request

Call `sdk.enableInteractiveExperiences(provider)` once, after `AdMoai.initialize`. From then on,
every decision request carries `interactiveExperience`:

- `supported: true`;
- the provider's `availableKeys`, as `availableAttributeKeys`.

Notes:
- `sdk.interactiveExperiencesEnabled` reads it back.
- `sdk.disableInteractiveExperiences()` withdraws it and closes every Lead Generation form. Surveys stay open (see [Preference Collector surveys](#preference-collector-surveys)).
- A new provider replaces the old one and closes the forms opened with it.
- Updating the SDK alone never declares support.

**The seven Standard keys** are the only keys an app can declare and prefill:

| `StandardAttributeKey` | Wire key | Value you return | Limit |
|---|---|---|---|
| `firstName` | `firstName` | text | 256 characters (Unicode code points), trimmed, not blank |
| `lastName` | `lastName` | text | same |
| `fullName` | `fullName` | text | same |
| `email` | `email` | an email address | same; the form validates the format |
| `phone` | `phone` | a phone number | same; the form validates the format |
| `age` | `age` | a whole number as text, for example `'34'` | same; the form validates the range |
| `gender` | `gender` | exactly one of `female`, `male`, `other`, `prefer_not_to_say` | any other value is dropped |

There are no Custom keys: the advertiser's own questions are always typed by the viewer.

When and what to send:

- **Without the opt-in, this app is never served a Lead Generation ad**; the placement's other ads serve as usual. **The key list never decides whether an ad is served**: it only decides which fields arrive prefilled, and an empty list is valid.
- **Every decision request** carries the keys, read from `availableKeys` each time a request is built. Answer from memory, so the keys follow the user who is signed in now.
- **A key is a promise.** It means "if the viewer opens a form that asks for this, I can supply a value at that moment". Declare only keys you can fill for the current user.
- **Only key names leave the app with the request, never values.** Values go to the form, and only after the viewer tapped (step 5).
- **An empty set is valid.** It means "I host the form, I cannot prefill". The viewer types everything.

```dart
import 'package:admoai/admoai.dart';

/// Without prefill: support is declared and the form opens empty.
class NoPrefill implements LeadFormValueProvider {
  @override
  Set<StandardAttributeKey> get availableKeys => const <StandardAttributeKey>{};

  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
          Set<StandardAttributeKey> keys) async =>
      const {};
}

void optIn(AdMoai sdk) {
  sdk.enableInteractiveExperiences(NoPrefill());
  assert(sdk.interactiveExperiencesEnabled);
}
```

### Step 2: read the response

A creative with a form carries `creative.interactiveExperience`:

| Value | Meaning | What to do |
|---|---|---|
| `LeadGenerationExperience` | A Lead Generation form | Offer it (step 4) |
| `UnsupportedInteractiveExperience` | An experience this SDK cannot open here: an unknown type, a malformed descriptor, or a survey (open surveys through `creative.formExperience`, see [Preference Collector surveys](#preference-collector-surveys)) | **Do not show the creative**, unless you open it as a survey. A tap would lead nowhere |
| `null` | An ordinary creative | As always |

`LeadGenerationExperience` exposes:
- `formId`;
- `formInstanceId`;
- `preparedVersionId`;
- `prefillAttributeKeys`: the keys this form asks for, in order;
- `expiresAt` (UTC).

The launch address and the preparation token stay inside the SDK.

```dart
import 'package:admoai/admoai.dart';

bool hasLeadForm(Creative creative) => switch (creative.interactiveExperience) {
      LeadGenerationExperience() => true,
      UnsupportedInteractiveExperience() || null => false,
    };
```

- **The 15-minute deadline.** A served form must be opened before `expiresAt`, about 15 minutes after the response. The SDK judges it by the server's clock: the response's `Date` header, counted on a monotonic clock. A wrong device clock never expires a fresh form early, nor keeps an old one alive. A creative older than that cannot open: request a new ad instead of keeping it on screen.
- **No controller.** `sdk.createLeadFormController(creative, presentation:, host:)` returns `null` in three cases: the app has not opted in, the device cannot host the form, or the creative has no usable form. Do not show that creative: a tap would lead nowhere. The call never throws.

### Step 3: prewarm (optional)

`controller.prepare()` loads the form hidden, so the tap that follows shows it quickly. Call it when
the ad is on screen. Skipping it is fine: `open()` prepares too.

- **One controller per served creative.** Create it once, for example in `initState`.
- **At most two forms stay loaded and hidden at once.** A third `prepare()` waits, still `LeadFormIdle`. It starts by itself, oldest first, as soon as one of the two is shown, fails or is disposed. `open()` never waits: it loads at once.
- **Cost:** one hidden web view per prepared form.

### Step 4: the tap

On the viewer's tap, in this order:

1. Call `controller.open()` and **then read `controller.state.value`**. The state is up to date when `open()` returns.
2. If the state is `LeadFormExpired`, `LeadFormDisposed`, or a `LeadFormFailed` with `retryable == false`, nothing will open. Remove the ad or request a new one, and **do not fire the click**.
3. Otherwise fire the creative's click once: `sdk.fireClick(creative.tracking)`. The SDK never fires it.
4. Show `LeadFormView(controller: controller)` right after the tap (inline, or in a route), and **lay your own loading UI over it until the state is `LeadFormVisible`**. The form needs a moment to activate and prefill.
   - **Never hide the form's view while it loads**, and never wait for a state before mounting it: the view must be on screen, under your loading UI.
   - **Your loading UI always offers Close.** Before the form is visible it draws no close button of its own.
5. Call `controller.setVisible(true)` as soon as the screen with the view is on screen, even while your loading UI covers it, and `setVisible(false)` when it is not: the card collapsed, another route on top, the app in the background.
   - The SDK tells the form it is visible only once the form is ready, so a ready form goes `LeadFormVisible` at once.
   - A form that is ready, with its view on screen, but not reported visible within 30 seconds fails with `temporary_failure`, retryable; `retry()` shows it again without loading it again. The clock runs only while the app is in the foreground, the view is mounted in the route on top with TickerMode on, and your last `setVisible` report is not `false`. The SDK cannot see a view scrolled out of a list or kept in a hidden tab: report those with `setVisible(false)`, by the same rule, and the clock pauses.
   - **Visibility is yours to report on Flutter and Android.** The iOS SDK reports it by itself.
   - Form Open is counted only on real visibility. Without `setVisible(true)` the form stays hidden and nothing is counted.

A tap after a retryable failure (`LeadFormFailed(retryable: true)`) retries. The form opens as soon
as it is prepared again.

### Step 5: values

After the tap, the form activates and the SDK calls your provider's `lookUpValues(keys)`:

- **Which keys:** only the Standard keys **that form** asks for.
- **Where:** on the app's main isolate.
- **How fast:** answer within **1.5 seconds** (the shared contract's `prefillLookupTimeoutMs`), from what the app already holds in memory. Never call a server for it.
- **Late or failing answers:** an answer that comes late, throws, or arrives after the form was disposed or the user changed is ignored, and the form opens empty. The viewer is never blocked.
- **Dropped values:** blank values, values over 256 characters and a `gender` outside the four values are dropped. The form validates the rest. The viewer can change every prefilled field before sending.
- **Privacy:** the SDK never logs a value and never keeps one after handing it to the form.
- **Consent:** declare and return only data your users have allowed you to use for this, under your own consent rules. The SDK has no separate consent switch for prefill.

### Step 6: states

`controller.state` is a `ValueListenable<LeadFormState>`. The state is a sealed class, so a `switch`
tells you when you missed one.

| State | What the viewer sees | What your app does |
|---|---|---|
| `LeadFormIdle` | The creative | Nothing; `open()` on tap. A third prewarm waits here |
| `LeadFormPreparing`, `LeadFormPrepared` | The creative, or your loading UI after a tap | Nothing |
| `LeadFormActivating`, `LeadFormReadyToShow` | Your loading UI, over the form's view | Keep `setVisible(true)` while the view is on screen; offer Close |
| `LeadFormVisible` | The form | Remove your loading UI |
| `LeadFormSubmitting` | The form, sending | Do not close the form (hide your own close control) |
| `LeadFormSubmitted` (`leadId`, `submittedAt`) | The form's confirmation | Nothing; the website link may arrive (step 8) |
| `LeadFormFailed(errorCode, retryable: true)` | Your "Try again" and Close, over the form's view | Offer `controller.retry()` and Close; a tap (`open()`) retries too |
| `LeadFormFailed(errorCode, retryable: false)` | Nothing from this ad | Close the form, remove the ad or request a new one |
| `LeadFormExpired` | Nothing from this ad | Close the form, request a new ad |
| `LeadFormDisposed` | Nothing from this ad | The form ended (you disposed it, or the SDK did on a user change). Close it, remove the ad |

A failed submission is shown by the form itself, which keeps the viewer's answers. The app is not
told and does nothing.

### Step 7: closing

| How it closes | What your app is told | What your app does |
|---|---|---|
| The form's close button (full screen only) | `LeadFormHost.onRequestClose` | Pop the route, `dispose()` |
| The form's "Not now" | `onRequestClose` | Close and `dispose()` |
| After a submission, the confirmation's close | `onRequestClose` | Close and `dispose()` |
| System back (Android). `LeadFormView` hands it to the form, which goes back one stage, or asks to close on its first stage and on Confirmation | `onRequestClose` only when the form asks | Close and `dispose()` on `onRequestClose`; never on back itself |
| A back swipe or back gesture that pops your route (iOS edge swipe, Android predictive back) before the form is visible | Nothing: your route's `push(...)` future completes | `dispose()`. While the form is visible, `LeadFormView` keeps the route (the iOS edge swipe is off and Android's Back goes to the form), so the form's own close is the way out |
| Your loading UI's Close, before the form is visible (full screen and inline) | n/a | `setVisible(false)`, remove the view, `dispose()` |
| Your own close control (inline cards draw their own) | n/a | `setVisible(false)`, remove the view, `dispose()`. Not while `LeadFormSubmitting` |
| The SDK closes it: `setUserConfig` with another user id, `disableInteractiveExperiences()` (Lead Generation forms only), `disablePreferenceCollector()` (surveys only), a new provider, `disposeAllLeadForms()`, `sdk.dispose()` | `state` becomes `LeadFormDisposed` | Remove the view and the ad |
| A final failure or the deadline | `state` becomes `LeadFormFailed(retryable: false)` or `LeadFormExpired` | Remove the view and the ad |

After any close of a Lead Generation form, **hide the creative or request a new ad**. Never open the
same creative again: its form instance has ended. A survey is the exception: a survey that was opened
can be reopened from the same loaded ad, see
[Expiry and recovery](#expiry-and-recovery). `dispose()` is safe to call twice.

While the form is visible, `LeadFormView` takes Android's system back press and hands it to
`controller.handleBack()`. It returns `false`, sending nothing, before the form is visible, while you
have it hidden and after `dispose()`; the press is then yours. Your own back control can call
`controller.handleBack()` first and handle the press itself when it returns `false`.

### Step 8: the Website button and links

`LeadFormHost.onOpenExternalLink(controller, purpose, url)` asks your app to open a link:

| `LeadFormLinkPurpose` | When | |
|---|---|---|
| `privacyPolicy` | Any time the form is visible | The advertiser's privacy policy |
| `websiteCta` | Only after the viewer submitted the form, in this same session | The advertiser's website |

Open the URL **outside the form**, for example
`launchUrl(url, mode: LaunchMode.externalApplication)`. Use it exactly as given: add no token,
answer or identifier.
- **When the Website click counts:** only when the SDK hands the link to your app. The SDK fires it for you.
- **A re-opened sent form has no Website button.** If the same form instance is opened again after it was sent, it shows its "Thanks" confirmation only, and no Website click is counted.

### Request to tracking

| Event | Who fires it | When | SDK call | Double counting |
|---|---|---|---|---|
| Impression | Your app | When the creative is on screen | `sdk.fireImpression(creative.tracking)` | Fire once per creative shown |
| Click | Your app | On the tap, after `open()` left a state that will open | `sdk.fireClick(creative.tracking)` | Once per tap; the SDK and the form never fire it |
| Form open | The SDK | The first time the form is really visible (`setVisible(true)`) | none: automatic | Once per form instance, from the URL the activation gave |
| Form start | The SDK | The viewer's first interaction with a field | none: automatic | Once per form instance |
| Form submit | Admoai's form service, on the server | When the lead is accepted | none | Server side; never fire it yourself |
| Website click | The SDK | When it hands the website link to your app (step 8) | none: automatic | Once per form instance, and only with a handed link |

Never fire the form's events yourself. Form-event beacons are sent through the SDK's own tracking
transport:
- **Attempts:** three, at once, then after one second, then after two more.
- **Retried:** a network error or a 5xx answer.
- **Not retried:** any other status counts as delivered; a 4xx is final.

### Errors

`LeadFormFailed.errorCode` says why; `retryable` says what to do. **Decide from `retryable`, never
from the code**, and never show the code to the viewer.

| `errorCode` | Retryable | Meaning |
|---|---|---|
| `temporary_failure` | yes | The form page could not load or answer in time: a 5xx, 408 or 429 answer, no network, or a handshake deadline missed (deadlines count only the time your app is in the foreground). `retry()` loads it again. Also a ready form your app did not show within 30 seconds; then `retry()` shows it again |
| `rate_limited` | yes | The form service is busy. `retry()` |
| `renderer_gone` | yes before the form activated, no after | The system stopped the form's web content |
| `form_not_available` | no | The form's page answered 404 or another 4xx, or the form is no longer served |
| `navigation_blocked` | no | The page tried to leave the form, so the SDK ended it. Same on Android and iOS |
| `reloaded` | no | Android only: the form's page reloaded after it activated, so what the viewer typed is gone. On iOS a reload is a refused navigation, `navigation_blocked` |
| `bridge_error` | no | The page speaks a bridge version this SDK does not know, answered a step with a message the SDK refuses, or a message could not be sent |
| `surface_unavailable` | no | The device could not create the form's web view (Lead Generation then stays off until the app restarts), or this creative's launch address was refused (that form only) |
| `unauthorized`, `revoked` | no | The form's preparation was refused or withdrawn |

An expired preparation is never a `LeadFormFailed`: it is `LeadFormExpired`. The codes are the same
in the iOS and Android SDKs.

| Viewer sees | Show |
|---|---|
| A retryable failure after a tap | A "Try again" that calls `retry()`, or a close |
| A final failure, expiry or disposal | Nothing from this ad: close the form and remove the ad |

### Journey Lead Forms

A Journey screen can be a Lead Generation form. Such a screen is served as a creative with the
same descriptors as any Lead Generation creative (`interactiveExperience` and `formExperience`) and
is handled exactly like one, with the same controller flow, steps 1 to 8.

Journey rules (see [Journey Ads](#journey-ads)):
- **Same session, every request.** Declare support on every request of the session, with the same `sessionId`.
- **No support, no form screen.** A request that does not declare support never gets a Lead Generation screen. The Journey resumes at that screen once support is declared again.
- **The screen's own tracking.** Fire its impression and click like any other Journey screen; the form's own events are the SDK's (see the tracking table).
- A Journey can also have survey screens: see [Journey surveys](#journey-surveys).

### Platform notes

- **Rotation and rebuilds.** The controller owns the native view, and `LeadFormView` only attaches it. A rebuild or a rotation never reloads the form or loses what the viewer typed. Keep the controller in a `State` (or your own model) that outlives the rebuild.
- **Process death.** A form does not survive it. Request a new ad when your app comes back.
- **Inside a scrolling list.** Pass `gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)}` to `LeadFormView` (as the inline quick start does), or a drag on the form scrolls the list instead of the form and the lower fields stay out of reach.
- **Lazy lists.** A list disposes a card that scrolls away, and with it an opened inline form and what the viewer typed. Keep the opened card alive (the quick start uses `AutomaticKeepAliveClientMixin`), or keep the controller above the list. Fire the impression once per served ad, not once per build. A kept-alive card scrolled out of view is still mounted: pass `inViewport: false` to `LeadAd` while it is out of view (from your visibility detector) and `true` when it returns. `LeadFormFrame` folds it into its one `setVisible` report, so the form is not counted as seen and Back stays yours.
- **Keyboard and insets.** These are yours:
  - full screen: put the view in a `Scaffold` (it resizes for the keyboard) and a `SafeArea`;
  - inline: give it a fixed height and keep the card above the keyboard.
- **Dark mode and accessibility.** The form follows the advertiser's design and the system's text size. Screen readers read it like any web content.
- **What the secure surface guarantees.**
  - Only the form's own address loads, and only its own origin can talk to your app.
  - No popups, no navigation away, and no file or content access.
  - No prompt can come from the form: camera, microphone, location, motion and file requests are refused, and JavaScript dialogs are answered without any UI.
  - No link menu or link preview. On Android, the text selection toolbar keeps copy and paste but offers no Share, Web search or text-processing apps.
  - Waiting times count only while your app is in the foreground: a viewer who switches apps while the form loads does not come back to a failure. The 15-minute deadline is the server's and keeps running.
  - On iOS, no website data is kept; on Android it has its own profile where the device supports one.
  - The SDK never logs the preparation token, a value or a tracking URL.

### Testing your integration

- **Ad Manager setup.** Ask your Admoai contact to turn Lead Generation on for a test placement, and set up a Lead Generation ad on it in the Ad Manager.
- **Logs.** Turn on SDK logging (`SDKConfig(logger:)` at `Level.FINE`). The SDK logs states, refusals and codes, never values.
- **Check, in this order:**
  - the request carries `interactiveExperience` (only key names);
  - the ad's `interactiveExperience` is a `LeadGenerationExperience`;
  - the tap shows your loading UI, then the form with your prefilled values;
  - the close paths of step 7 each remove the ad;
  - after a submission, the Website button opens your browser.
- **Failure cases:**
  - Airplane mode before the tap → "Try again", then a working form after `retry()`.
  - Leave a served ad on screen for 16 minutes, then tap → `LeadFormExpired`, and no click is fired.
- **Before release:** test on a real device on each platform you ship.

### For AI coding agents

Do:
- Opt in with `enableInteractiveExperiences` and send `apiVersion: '2025-11-01'`.
- Know that without the opt-in no Lead Generation ad is served, and that the key list only decides prefill, never serving: an empty list is valid.
- Declare only Standard keys you can fill now.
- Create one controller per served creative, and call `prepare()` when the ad is shown.
- On tap: `open()`, read the state, then `fireClick` only if the state will open.
- Show a loading UI until `LeadFormVisible`, and call `setVisible(true/false)`.
- Close and `dispose()` on `onRequestClose`, on `LeadFormDisposed`, `LeadFormExpired` and a final `LeadFormFailed`; then remove the ad.
- Open links outside the form, unchanged.

Do not:
- Invent Custom keys.
- Send values in the request, or call a server in `lookUpValues`.
- Fire the click before `open()`, fire it twice, or fire form events yourself.
- Close the form while `LeadFormSubmitting`.
- Hide the form's view while it loads, or wait for a state before mounting it: lay your loading UI over it.
- Leave any state without a Close: loading and retryable failures need yours.
- Re-open a creative after its form closed.
- Branch on `errorCode` instead of `retryable`.
- Put the form's URL in a browser.

## Preference Collector surveys

A Preference Collector ad is a short survey: one to eight steps of questions (short text, single
choice, multiple choice), then an optional confirmation. Like a Lead Generation ad, it is a
**native creative that your app renders**, and on tap the survey opens in the same secure web view
that the SDK owns. It runs on the same controller, view and host as a Lead Generation form, so
everything in [Lead Generation forms](#lead-generation-forms) applies, steps 3 to 8, except what
this section names.

The same section exists, with the same headings in the same order, in the iOS and Android SDK
READMEs.

### What it is and what you need

| Need | Value |
|---|---|
| Package | `admoai: ^0.11.0` (the first version with surveys) |
| API version | `SDKConfig(apiVersion: '2025-11-01')`, or later. **On `2025-01-01` the engine serves no survey**, and the SDK logs a warning when you declare surveys without one or with an older one |
| Everything else | As for Lead Generation forms: Flutter, iOS, Android, network permission, device and links |
| Values | None. A survey never asks your app for a value; you need no `LeadFormValueProvider` |

### Step 1: declare surveys

Call `sdk.enablePreferenceCollector()` once, after `AdMoai.initialize`. It is separate from the
Lead Generation opt-in: declare either, or both.

- `sdk.preferenceCollectorEnabled` reads it back. It is `false` on a device that cannot host the form.
- `sdk.disablePreferenceCollector()` withdraws it and closes every open survey. Lead Generation forms stay open.
- `sdk.disableInteractiveExperiences()`, the Lead Generation opt-out, closes Lead Generation forms only. Surveys stay open.
- A change of signed-in user (`setUserConfig` with another id), or `sdk.disposeAllLeadForms()` on sign-out, closes forms of both types, so no one sees another person's saved answers.
- **Without the declaration, this app is never served a survey** and never opens one; the placement's other ads serve as usual.
- Updating the SDK alone never declares surveys.

What the request carries, `interactiveExperience.supportedTypes`:

| Lead Generation opt-in | Surveys declared | `supportedTypes` |
|---|---|---|
| off | off | no `interactiveExperience` at all |
| on | off | absent (Lead Generation only, as in 0.9.0) |
| off | on | `["preference_collector"]`, with an empty key list |
| on | on | `["lead_generation", "preference_collector"]` |

```dart
import 'package:admoai/admoai.dart';

/// Your app's one `AdMoai.initialize` call, on the API version that serves
/// surveys, then the declaration. Never initialize a second time for surveys:
/// add the two survey lines to the call you already have.
Future<AdMoai> startWithSurveys() async {
  final sdk = await AdMoai.initialize(
    config: SDKConfig(
      baseUrl: 'https://your-engine.example',
      apiVersion: '2025-11-01',
    ),
  );
  sdk.enablePreferenceCollector();
  return sdk;
}

/// Surveys only: no value provider, no Lead Generation opt-in.
bool declareSurveys(AdMoai sdk) {
  sdk.enablePreferenceCollector();
  // False on a device that cannot host the form: no survey will be served.
  return sdk.preferenceCollectorEnabled;
}
```

### Step 2: read the response

Read `creative.formExperience`, a `FormExperience?`. It is set for any creative with a form the
SDK can open, a survey or a Lead Generation form, whether or not you declared it:

- `type`: a `FormExperienceType`, `preferenceCollector` or `leadGeneration`, compared with `==`. It is open: a type a later SDK adds is a new value, never an error. Read `type.wireName` to log it.
- `formId`, `formInstanceId`, `preparedVersionId`, `expiresAt` (UTC), as for Lead Generation.
- `null` for an ordinary creative, and for a form this SDK cannot open. **Do not show a creative whose `formExperience` is `null` while it carries an `interactiveExperience`**: a tap would lead nowhere.

`creative.interactiveExperience` does not change: a survey reads there as an
`UnsupportedInteractiveExperience` with `type: 'preference_collector'`, so code written for 0.9.0
keeps compiling and keeps leaving surveys alone.

```dart
import 'package:admoai/admoai.dart';

bool isSurvey(Creative creative) =>
    creative.formExperience?.type == FormExperienceType.preferenceCollector;
```

### Step 3: the controller

`sdk.createFormController(creative, presentation:, host:)` opens any form type, a survey or a Lead
Generation form, and returns the same `LeadFormController` as `createLeadFormController`. It returns
`null`, never throws, when the creative's type was not declared, the device cannot host the form, or
the creative has no usable form. **Do not show that creative.**

The [Lead Generation Quick start](#lead-generation-quick-start)'s form screens open a survey unchanged. Declare surveys as in step 1
and, in `LeadAd._start`, call `createFormController` where it calls `createLeadFormController`: the
same arguments and the same controller. Everything else is the same code: prewarm, the tap, the
loading UI with its Try again and Close, every state, closing and the links (Lead Generation steps 3
to 8). The differences are these:

- **No values.** Step 5 does not apply: the SDK asks your app for nothing and sends no prefill.
- **Completion.** `LeadFormSubmitted.responseId` is the survey's receipt (`response_…`). It reads the same value as `leadId`; prefer `responseId` for surveys.
- **The Website button** is offered only when the advertiser turned it on in the survey's confirmation. It counts as in Lead Generation step 8.
- **The names.** The `LeadForm*` types (`LeadFormController`, `LeadFormView`, `LeadFormHost`, `LeadFormState` and its states) drive every form type, surveys included. Keep the creative to know which type a controller drives: `creative.formExperience?.type`.

```dart
import 'package:admoai/admoai.dart';

/// The Quick start's controller call, for every form type the app declared.
LeadFormController? formFor(AdMoai sdk, Creative creative,
        LeadFormPresentation presentation, LeadFormHost host) =>
    sdk.createFormController(creative, presentation: presentation, host: host);

/// The survey's receipt once it completed, or null before.
String? surveyReceipt(LeadFormController controller) =>
    switch (controller.state.value) {
      LeadFormSubmitted(:final responseId) => responseId,
      _ => null,
    };
```

A survey on its own, without the Quick start: an inline card that opens on tap and tells your app
how it ended. It leaves out the Quick start's route and app-lifecycle visibility (`LeadFormFrame`):
add that before you ship.

```dart
import 'dart:async';

import 'package:admoai/admoai.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// A survey creative as an inline card. [onDone] hears, once, how it ended:
/// `completed` or `closed` (the viewer closed it, after or before submitting),
/// `expired`, `failed <code>`, or `ended` (the SDK closed it: a withdrawn
/// declaration, another signed-in user, `disposeAllLeadForms()`). Remove the
/// card and the ad then. After a retryable failure the card shows Try again;
/// your app can also call [SurveyCardState.retry] through a
/// `GlobalKey<SurveyCardState>`. The card draws its own Close (inline forms
/// do), hidden while the survey is submitting. A new [creative] gets a new
/// controller.
class SurveyCard extends StatefulWidget {
  const SurveyCard({
    super.key,
    required this.sdk,
    required this.creative,
    required this.onDone,
  });

  final AdMoai sdk;
  final Creative creative;
  final void Function(String outcome) onDone;

  @override
  State<SurveyCard> createState() => SurveyCardState();
}

class SurveyCardState extends State<SurveyCard> implements LeadFormHost {
  LeadFormController? _controller;
  bool _open = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  /// A new creative is a new serve: never reuse the old one's controller.
  @override
  void didUpdateWidget(SurveyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creative != widget.creative) {
      _release();
      _open = false;
      _submitted = false;
      _start();
    }
  }

  void _start() {
    _controller = widget.sdk.createFormController(widget.creative,
        presentation: LeadFormPresentation.inline, host: this);
    final controller = _controller;
    if (controller == null) return; // not declared, or no usable form: show nothing
    controller.state.addListener(_onState);
    unawaited(controller.prepare());
    widget.sdk.fireImpression(widget.creative.tracking);
  }

  void _onState() {
    switch (_controller?.state.value) {
      // Submitted: keep the survey open; its confirmation (and Website
      // button) may follow. It ends when the viewer closes it.
      case LeadFormSubmitted():
        _submitted = true;
      case LeadFormExpired():
        _endAfterFrame('expired');
      case LeadFormFailed(:final errorCode, retryable: false):
        _endAfterFrame('failed $errorCode');
      case LeadFormDisposed():
        _endAfterFrame('ended');
      default:
        break; // a retryable failure shows Try again below
    }
  }

  /// Loads the survey again after a retryable failure (offline, a server
  /// error). Does nothing in any other state.
  Future<void> retry() async {
    final controller = _controller;
    final state = controller?.state.value;
    if (controller == null || state is! LeadFormFailed || !state.retryable) {
      return;
    }
    await controller.retry();
  }

  void _tap() {
    final controller = _controller;
    if (controller == null || _open) return;
    unawaited(controller.open());
    final state = controller.state.value;
    if (state is LeadFormExpired ||
        state is LeadFormDisposed ||
        (state is LeadFormFailed && !state.retryable)) {
      return;
    }
    widget.sdk.fireClick(widget.creative.tracking); // once, on the tap that opens
    setState(() => _open = true);
  }

  @override
  void onRequestClose(LeadFormController controller) =>
      _endAfterFrame(_submitted ? 'completed' : 'closed');

  @override
  void onOpenExternalLink(
      LeadFormController controller, LeadFormLinkPurpose purpose, Uri url) {
    // The privacy policy, or the Website button after the survey: open it
    // outside the form. The survey stays open.
    unawaited(launchUrl(url, mode: LaunchMode.externalApplication));
  }

  /// Tells the app after the current frame, never while Flutter builds or
  /// tears down widgets, and only while the card is still mounted.
  void _endAfterFrame(String outcome) {
    if (!_release()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onDone(outcome);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Lets the controller go, once. False if it was already released.
  bool _release() {
    final controller = _controller;
    if (controller == null) return false;
    _controller = null;
    controller.state.removeListener(_onState);
    scheduleMicrotask(() {
      controller.setVisible(false);
      unawaited(controller.dispose());
    });
    return true;
  }

  @override
  void dispose() {
    _release(); // the app removed the card: nothing to report
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    if (!_open) {
      return ListTile(title: const Text('Take the survey'), onTap: _tap);
    }
    WidgetsBinding.instance
        .addPostFrameCallback((_) => controller.setVisible(true));
    return SizedBox(
      height: 480,
      child: Stack(children: [
        LeadFormView(controller: controller),
        ValueListenableBuilder<LeadFormState>(
          valueListenable: controller.state,
          builder: (_, state, __) => Align(
            alignment: Alignment.topRight,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (state is LeadFormFailed && state.retryable)
                TextButton(
                    onPressed: () => unawaited(retry()),
                    child: const Text('Try again')),
              // Your own close control (step 7), never while submitting.
              if (state is! LeadFormSubmitting)
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      _endAfterFrame(_submitted ? 'completed' : 'closed'),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}
```

`LeadFormSubmitted` is the moment the survey completed: remember it, as the card does, and keep the
survey on screen until the viewer closes it, since its confirmation and Website button may follow.
Once the controller is disposed, its state is `LeadFormDisposed` whether the survey was completed or
closed partway. To let the viewer reopen it (see [Expiry and recovery](#expiry-and-recovery)), keep the
creative and show a new `SurveyCard` for it: the new card makes a new controller.

### What the SDK reports

| Event | Who fires it | When |
|---|---|---|
| Impression, click | Your app | As for Lead Generation: impression when shown, the click once on a tap that will open |
| Form open, form start | The SDK | As for Lead Generation, once per survey instance |
| Step reached | The SDK | The first time each question step is visible, once per step and survey instance, even if the viewer goes back to it |
| Website click | The SDK | Only when the SDK hands the confirmation's website link to your app |
| Survey completed | Admoai, on the server | When the response is accepted; never fire it yourself |

Each step's address comes from the survey page, sealed by Admoai; the SDK fires it as given and
never adds the step to it. Never fire a survey's events yourself.

### Expiry and recovery

- **The 15-minute deadline** is the same as for Lead Generation, but a survey not opened in time moves to `LeadFormExpired` by itself, without a tap: listen to `controller.state`. Stop showing the creative, never fire its click, and request a new ad; the survey does not prepare again. The deadline is real time: if it passes while the app is in the background, the survey moves to expired as soon as the app comes back.
- **Offline, or the page answered HTTP 408, 429 or 5xx** before the survey opened: `LeadFormFailed('temporary_failure', retryable: true)`; `retry()` loads it again for the same survey.
- **The page answered any other HTTP 4xx** (such as 404) before the survey opened: `LeadFormFailed('form_not_available', retryable: false)`. Dispose the controller and stop showing the creative; retrying cannot help.
- **A submission whose answer was lost**: the survey page asks the form service and shows the result; your app only sees `LeadFormSubmitted` when the response was accepted.
- **The web content stopped** before the survey opened: `LeadFormFailed('renderer_gone', retryable: true)`; `retry()` loads it again. After it opened: `LeadFormFailed('renderer_gone', retryable: false)`. Close it and remove the ad.
- **Answers are saved step by step** by the survey page, never by your app. Your app is not told whether the viewer answered any step: a close looks the same either way, and a partial response is the advertiser's, in their reporting.
- **Reopening the same ad.**
  - A served survey ad can be opened for the first time within 15 minutes of being served.
  - Once opened, reopening the same loaded ad restores that session's saved answers while the session is valid: 60 minutes from the first open. Reopen it with a new controller from `createFormController` for the same creative, as the controller you disposed cannot open again.
  - A newly loaded ad starts blank. The earlier answers stay with the advertiser as a partial response.
  - After the survey was completed, tapping the same ad shows the completed outcome, never a second response.

### Journey surveys

A Journey Takeover can have survey screens. Such a screen is a creative that carries both the survey
descriptor (`formExperience`, type Preference Collector) and Journey metadata (`isJourneyAd()` is
true). Open it exactly like a survey on a standard Ad, with the same controller, steps, states and
tracking. Keep your Journey integration as it is ([Journey Ads](#journey-ads)): the same `sessionId`,
the same `journeyOpt`, the same Journey beacons.

- **Recognise it by `formExperience`, never by `interactiveExperience`.** In this SDK a survey reads as
  unsupported in `interactiveExperience`, so code that routes on that field hides the screen and the
  viewer never sees that stage. A survey screen is never served without its descriptor. Do not rely
  on the template key, the content keys or a click destination (it has none) to recognise it.
- **Declare surveys, on API version 2025-11-01.**
  - Without `enablePreferenceCollector()`, a Journey that has any survey screen is never started for
    this app. The whole Journey is kept out, its other screens included, and the request is served
    ordinary ads, or no ad.
  - The response gives no warning or error about it.
  - The older API version, 2025-01-01, serves no Journey at all.
- **The viewer is past the survey stage as soon as its screen is served.**
  - Stages advance when the engine serves a screen, never on a tracking event. Whether the viewer
    opens the survey, answers it, answers part of it, closes it, or lets it expire, the next Journey
    request of the same session is offered the next stage.
  - Request the next screen as you always do.
- **Survey events never complete a Journey.**
  - A survey screen carries no completion beacon for a survey event, so there is nothing to fire.
  - A Journey that completes on its final stage completes when that stage's screen is served, also
    when it is the survey: `isJourneyCompletion` is then true.
  - It means the final screen was served, not that the survey was answered.
  - Fire a `custom_event` completion only from `tracking.completions`, as for any Journey.
- **A request that cannot show the survey at its stage** (surveys not declared, or a playground
  request) gets ordinary ads, and the Journey keeps its place: nothing is closed, skipped or counted.
  The next request that can show surveys gets the survey screen.
- **A survey that can no longer serve ends the Journey.**
  - When the advertiser's survey stops being ready, is removed, or its Journey stops being eligible,
    the engine closes that Journey and serves ordinary ads. It never skips the survey stage.
  - Your app sees an ordinary creative, or no ad, on the next request.
- **After a Journey completes**, the next Journey request of the same session can start it again,
  with a new `journeyInstanceId`. A survey screen then carries a new form instance of the same
  survey. Only the deal's frequency cap, which applies when the request carries a user id, limits
  that.
- **Every serve is a new form instance.** Two serves of the same screen have different
  `formInstanceId`s. Never reuse a controller across serves: create one per creative.
- Never fire a survey's events yourself; fire the Journey's impression and click as for any screen.

```dart
import 'package:admoai/admoai.dart';

/// A Journey screen that is a survey: open it like any survey, with a new
/// controller per serve.
bool isJourneySurvey(Creative creative) =>
    creative.isJourneyAd() &&
    creative.formExperience?.type == FormExperienceType.preferenceCollector;

/// The next screen of the viewer's Journey on [placement]. Pass the same
/// [sessionId] on every request of the session, and the viewer's current
/// choice as [journeyOpt] (never a hard-coded opt-in). The stage after a survey
/// comes on the next request, whatever the viewer did with the survey.
Future<Creative?> nextJourneyScreen(
  AdMoai sdk,
  String placement, {
  required String sessionId,
  required JourneyOpt journeyOpt,
}) async {
  final request = sdk
      .createRequestBuilder()
      .addPlacement(key: placement)
      .setSessionId(sessionId)
      .setJourneyOpt(journeyOpt)
      .build();
  final response = await sdk.requestAds(request);
  final decision = response.body.data?.firstOrNull;
  if (decision == null || decision.isNoAd) return null;
  return decision.creatives?.firstOrNull;
}
```

### For AI coding agents

Do:
- Declare with `enablePreferenceCollector()` and send `apiVersion: '2025-11-01'`.
- Read `creative.formExperience`, open it with `createFormController`, and follow Lead Generation steps 3, 4, 6, 7 and 8.
- Read the receipt from `LeadFormSubmitted.responseId`.
- In a Journey, recognise a survey screen by `formExperience` and `isJourneyAd()`, and request the next stage with the same session whatever the viewer did with the survey.

Do not:
- Add a `LeadFormValueProvider` for surveys, or expect `lookUpValues` to be called.
- Show a creative whose `formExperience` is `null` while it carries an `interactiveExperience`, or one `createFormController` refused.
- Fire step, form or completion events yourself, or add anything to a link.
- Wait for a survey's outcome to advance a Journey, or treat `isJourneyCompletion` as "the survey was answered".

## Admoai standard formats

Admoai defines seven standard ad formats. Each has a fixed set of content keys and a fixed set of
tracking events. The decision response tells your app what to show; your app draws it and reports
what the user did. **The SDK draws none of them**: it decodes the response and gives you the
tracking helpers.

| Format | Format key | What it is | Section |
|---|---|---|---|
| Native Display | `card` | One image with optional text and one destination. | [Native Display](#native-display) |
| Carousel | `carousel` | Two to ten slides, each with its own destination. | [Carousel](#carousel) |
| Tap-to-expand | `expandable_banner` | A small teaser that expands into a larger view. | [Tap-to-expand](#tap-to-expand) |
| Branded Assets | `branded_assets` | A transparent branded image, for example a vehicle marker on a map. | [Branded Assets](#branded-assets) |
| Standard Video | `standard_video` | A video with a poster image and playback tracking. | [Standard Video](#standard-video) |
| Sponsored Pin Locations | `sponsored_pin_location` | An advertiser's real places, shown as pins on your map. | [Sponsored Pin Locations](#sponsored-pin-locations) |
| Save to Wallet | `save_to_wallet` | A native creative whose tap leads to a pass the viewer can keep in their phone's wallet. Served only after your app declares it. | [Save to Wallet](#save-to-wallet) |

An operator can also create a template **based on** a standard and add fields of their own. See
[Templates based on a standard](#templates-based-on-a-standard).

### What you need

- **SDK 0.7.0 or newer.** Older versions decode the response but do not expose the format metadata
  or the Carousel slides, and have no slide, expand, close or asset-tap helpers.
- **`apiVersion: "2025-11-01"` in `SDKConfig`**, as in [Quick Start](#1-initialize-the-sdk). The SDK
  sends the version header only when `apiVersion` is set. Without it the engine answers with
  its default version, `2025-11-01` from 4 January 2027 (see [API version](#api-version)). On
  `2025-01-01` the engine skips standard-format campaigns (warning `10025`, so the placement returns
  no ad from them) and serves a template based on a standard without its format metadata.
- **`url_launcher`** (and `video_player` for Standard Video) in your own `pubspec.yaml`: the SDK
  opens nothing and plays nothing.

### Detecting the format

Every creative served as a standard format has these fields on `creative.metadata` (`Metadata`).
All are nullable.

| Property | Meaning |
|---|---|
| `effectiveStandardFormatKey` | The standard the creative follows: one of the format keys above. |
| `effectiveStandardFormatVersion` | The version of that standard, a whole number starting at 1. A published version never changes. |
| `templateSource` | `admoai_standard` (the standard itself) or `based_on_standard` (an operator's template built on it). |
| `assetContext` | Branded Assets only: what the asset is for, today `vehicle_marker`. |

Choose the renderer from the format key, and always have a default case:

```dart
Widget? adFor(Creative creative) {
  switch (creative.metadata?.effectiveStandardFormatKey) {
    case 'card':                   return NativeDisplayAd(creative: creative, sdk: sdk);
    case 'carousel':               return renderCarousel(creative);
    case 'expandable_banner':      return TapToExpandAd(creative: creative, sdk: sdk);
    case 'branded_assets':         return renderBrandedAsset(creative);
    case 'standard_video':         return StandardVideoAd(creative: creative, sdk: sdk);
    case 'sponsored_pin_location': return renderPins(creative);
    case 'save_to_wallet':         return SaveToWalletAd(creative: creative, sdk: sdk);
    default:                       return renderExistingWay(creative); // absent, or a value this app does not know
  }
}
```

The fields are `null` on ads that do not use a standard format, so your existing rendering does not
change. For a template based on a standard, the key and version are the standard's, not the
operator's template's: a derived Carousel still reports `carousel`. In the default case do not
crash and do not throw; if your app cannot render the creative, show nothing for the slot and fire
no event. Do not branch on `templateSource` or the version to hide an ad.

### Optional content: absent means not set

Some content keys are optional. When an operator leaves one empty, Admoai leaves it out of the
response: it never sends an empty string, an empty image or a placeholder. So a missing key is
normal and never an error. Hide the widget for it; do not show a blank label, an empty image or a
default text, and lay the ad out so it looks right without each optional key.

The examples in the format sections use this helper. It returns a string value, or `null` when the
key is absent, empty or not a string:

```dart
import 'package:admoai/admoai.dart';

extension ContentText on List<Content> {
  String? text(String key) {
    final value = getContent(key)?.value;
    return value is String && value.isNotEmpty ? value : null;
  }
}

extension CreativeResponse on Creative {
  /// Changes with every decision response: the signed impression URL is new each time.
  String get responseId => tracking.impressions?.firstOrNull?.url ?? '';
}
```

`responseId` is how the widgets notice that a parent has swapped in a new ad at the same position
(Flutter then reuses the `State` and does not call `initState` again): `didUpdateWidget` resets
their own state when it changes.

### Who does what

| Admoai | Your app |
|---|---|
| Decides which ad is served and which format it uses. | Draws the format. |
| Sends the content for each key, and only the keys that have a value. | Treats a missing key as "not set". |
| Signs every tracking URL and removes duplicate events on the server. | Calls the tracking helper at the right moment, and passes it the object it received. |
| | Opens the destination when the user taps, and fires the click only when it opened. |

Never build or edit a tracking URL. Fire impressions from your own visibility callback, only when
the ad is really on screen.

### Tolerant-reader rules

1. **Ignore unknown fields.** Admoai adds fields over time without a new API version.
2. **Strings with a fixed set of values are open sets**: format keys, template sources, content types, styles and tracking keys. A value you do not know must not crash your app.
3. **A `switch` over a server string needs a `default`.**
4. **Absent is not an error.**
5. **Find a content entry by its `key`, never by its index.** The exception is Carousel slides, which you render in the order sent.
6. **One bad entry is not a bad ad.** The SDK drops a malformed entry and keeps the rest; do the same in your own parsing.

### Tracking at a glance

| Format | Fire | Never fire |
|---|---|---|
| Native Display | `fireImpression`, `fireClick` | |
| Carousel | `fireImpression`, `trackSlideView` (first slide), `trackSlideChange` (every move, `SlideChange.user` or `SlideChange.automatic`), `trackSlideClick` | `fireClick`; `trackSlideView` and `trackSlideChange` for the same move |
| Tap-to-expand | `fireImpression`, `fireExpand`, `fireClose`, `fireClick` | `fireClick` on expand |
| Branded Assets | `fireImpression`, `fireAssetTap`, `fireClick` | `fireClick` for a tap that opens nothing |
| Standard Video | `fireImpression`, `fireVideoEvent`, `fireClick` | a skip event, `fireClick` without a destination |
| Sponsored Pin Locations | see [Sponsored Pin Locations](#sponsored-pin-locations) | |
| Save to Wallet | `fireImpression`, `fireClick` | anything about the pass itself: Admoai counts the saves |

The SDK never fires anything on its own.

## Native Display

Native Display is one image with optional text and one destination. The format key is `card`.
It needs `apiVersion: "2025-11-01"`.

### Content keys

| Key | Type | Required |
|---|---|---|
| `image` | image | Yes |
| `destination_url` | url | Yes |
| `brand_logo` | image | No |
| `headline` | text | No |
| `supporting_text` | text | No |
| `cta_text` | text | No |

The simplest valid ad is an image and a destination. Hide any optional element whose key is absent.

`creative.template?.style` is `compact`, `default` or `tall`; each response carries exactly one.
An operator can allow several styles on one ad and each decision picks one, so support all three.
`style` is nullable: fall back to `default`.

### Tracking

| Event | When | Call |
|---|---|---|
| Impression | The ad is on screen. | `sdk.fireImpression(creative.tracking)` |
| Click | The user taps and the destination opens. | `sdk.fireClick(creative.tracking)` |

Native Display has one click, with the key `default`; `fireClick` uses it when you pass no key.

The examples fire the impression after the first frame in which the ad has what it needs to
render, which is the minimum visibility signal: it does not know whether the ad is in the
viewport. In a scrolling list use your own rule (for example a visibility package) and call the
same method from it.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

class NativeDisplayAd extends StatefulWidget {
  const NativeDisplayAd({super.key, required this.creative, required this.sdk});
  final Creative creative;
  final AdMoai sdk;

  @override
  State<NativeDisplayAd> createState() => _NativeDisplayAdState();
}

class _NativeDisplayAdState extends State<NativeDisplayAd> {
  String? _impressionFor;

  @override
  void initState() {
    super.initState();
    _scheduleImpression();
  }

  @override
  void didUpdateWidget(NativeDisplayAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creative.responseId != widget.creative.responseId) {
      _scheduleImpression();                                 // a new ad in the same widget
    }
  }

  // Your visibility callback: replace the post-frame callback with your own rule.
  void _scheduleImpression() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final creative = widget.creative;
      final c = creative.contents;
      if (!mounted || c.text('image') == null || c.text('destination_url') == null) return;
      if (_impressionFor == creative.responseId) return;     // once for each served ad
      _impressionFor = creative.responseId;
      widget.sdk.fireImpression(creative.tracking);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.creative.contents;
    final image = c.text('image');
    final destination = c.text('destination_url');
    if (image == null || destination == null) return const SizedBox.shrink();
    final height = switch (widget.creative.template?.style) {
      'compact' => 120.0,
      'tall' => 360.0,
      _ => 220.0,
    };
    final logo = c.text('brand_logo');                       // hide when null
    final headline = c.text('headline');
    final body = c.text('supporting_text');
    final cta = c.text('cta_text');

    return GestureDetector(
      onTap: () async {
        final creative = widget.creative, sdk = widget.sdk;  // this ad, even if the parent swaps it
        if (await launchUrl(Uri.parse(destination))) {       // only when it opened
          sdk.fireClick(creative.tracking);
        }
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Image.network(image, height: height, width: double.infinity, fit: BoxFit.cover),
        if (logo != null) Image.network(logo, height: 24),
        if (headline != null) Text(headline),
        if (body != null) Text(body),
        if (cta != null) Text(cta),
      ]),
    );
  }
}
```

## Carousel

<!-- Every Dart listing in this section is compiled by tool/readme_snippets.sh: keep each one self-contained, imports included. -->

A Carousel is one ad with two to ten slides. Each slide has its own image, destination and
tracking. The format key is `carousel` (`creative.metadata?.effectiveStandardFormatKey`). Standard
formats need `2025-11-01`: set `apiVersion: "2025-11-01"`, or leave it unset from 4 January 2027;
`2025-01-01` skips them.

The SDK draws nothing. You render the slides with your own pager, and you tell the SDK four
things: the Carousel appeared, a slide was shown first, the Carousel moved to another slide (and
who moved it), and a slide was tapped. This section is the whole contract: read it in order the
first time.

### Reading the slides

`creative.slides` is the list to render, in the order to render it. It is the server's order: never
re-sort it by `position`, which is the slide's number and is for information only. The list is
empty for any creative that is not a Carousel.

| `Slide` field | Type | Notes |
|---|---|---|
| `slideId` | `String` | stable across requests; use it as the identity of your list item |
| `position` | `int` | 1-based, informational |
| `contents` | `List<Content>` | `image` and `destination_url` (required), `headline`, `supporting_text`, `cta_text` (optional) |
| `tracking` | `SlideTracking?` | this slide's own trackers; a slide without it still renders |

Shared keys such as `brand_logo` and `disclaimer` are on the creative (`creative.contents`). Show
them once for the whole Carousel, and hide any optional element whose key is absent.

The examples below use these helpers; each example repeats the ones it needs, so it compiles on its
own. They open a slide's destination with [`url_launcher`](https://pub.dev/packages/url_launcher),
which is your app's dependency, not the SDK's:

```dart
import 'package:admoai/admoai.dart';

/// A slide's text content, or null when the key is absent: hide that element.
String? text(Slide slide, String key) {
  final value = slide.contents.getContent(key)?.value;
  return value is String && value.isNotEmpty ? value : null;
}

/// The Carousel's shared content, shown once for the whole Carousel.
String? sharedText(Creative creative, String key) {
  final value = creative.contents.getContent(key)?.value;
  return value is String && value.isNotEmpty ? value : null;
}

bool isCarousel(Creative creative) =>
    creative.metadata?.effectiveStandardFormatKey == 'carousel' &&
    creative.slides.isNotEmpty;
```

### What each tracker records

Every slide carries its own signed tracking URLs. You never read them: the SDK picks the right one
for each call.

| Tracker | What it records | Sent by | When | Billed |
|---|---|---|---|---|
| Impression | the Carousel was on screen | `fireImpression(creative.tracking)` | once, when the Carousel is visible | as the line item says |
| `slide_view` | the slide was seen | `trackSlideView(slide)`, and first by `trackSlideChange` and `trackSlideClick` | the first time the slide is on screen, once per response | never |
| `slide_swipe` | the **user** moved the Carousel to this slide (drag, arrow, dot) | `trackSlideChange(slide, SlideChange.user)` | once per slide per response | never |
| `slide_auto_swipe` | **your app** moved the Carousel to this slide on its own (auto-play timer) | `trackSlideChange(slide, SlideChange.automatic)` | once per slide per response | never |
| `default` click | the user tapped the slide and its destination opened | `trackSlideClick(slide, creative)` | on every tap that opens | as the line item says |

Ad Manager shows the swipes each slide received, manual and automatic added together, and how far
into the Carousel users get on average. No third-party tracker ever fires on a view or a swipe.

### Which call do I make when?

| What happened on screen | Call |
|---|---|
| The Carousel became visible (your visibility rule passed) | `sdk.fireImpression(creative.tracking)` once, then `sdk.trackSlideView(firstSlide)` |
| The user dragged to another slide and the pager came to rest | `sdk.trackSlideChange(slide, SlideChange.user)` |
| The user tapped an arrow or a dot and the pager came to rest | `sdk.trackSlideChange(slide, SlideChange.user)` |
| Your auto-play timer moved to the next slide | `sdk.trackSlideChange(slide, SlideChange.automatic)` |
| The user dragged while auto-play was running | `sdk.trackSlideChange(slide, SlideChange.user)` (the user moved it) |
| The Carousel looped back to a slide already reported | the same call as any move; the SDK sends nothing it already sent for this response |
| The user dragged a little and the pager snapped back to the same slide | nothing: the slide did not change |
| The user tapped a slide and its destination opened | `sdk.trackSlideClick(slide, creative)` |
| A new decision response replaced the Carousel | start again from the first row: a new response is counted again |

`trackSlideChange` sends the slide's `slide_view` first when it was not sent yet, then the swipe.
So a slide reached by a move needs no separate `trackSlideView`.

### The one rule for moves: report when the page settles, and say who moved it

- **Report once, after the pager comes to rest on a different slide.** Not on every scroll frame,
  not when the drag starts, not halfway. One settled move, one call. **Do not report from
  `PageView.onPageChanged`**: it fires at the halfway point of a drag, while the user's finger is
  still down and the page may still snap back. Listen for the scroll to end instead, with a
  `NotificationListener<ScrollNotification>` that waits for a `ScrollEndNotification`, and read the
  page then with `controller.page`.
- **Your app says who moved it.** No pager API tells you whether a page changed because of a finger
  or because of your own code. Remember it yourself: set "automatic" just before your timer scrolls,
  and treat every other move as the user's.
- **Pass the `Slide` you rendered**, never an index and never the creative.

### Example: a manual Carousel (`PageView`)

A `PageView` with a `PageController`, two arrows and a row of dots. A drag, a fling, an arrow and a
dot all end in a `ScrollEndNotification`; one `_settle` method reads the page that came to rest and
ignores a pager that came back to the slide it started from. Arrows and dots call `animateToPage`,
which is the user's move.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

String? _text(Slide slide, String key) {
  final value = slide.contents.getContent(key)?.value;
  return value is String && value.isNotEmpty ? value : null;
}

/// A Carousel only the user moves: drag, arrows, dots. No timer.
class ManualCarousel extends StatefulWidget {
  const ManualCarousel({super.key, required this.sdk, required this.creative});

  final AdMoai sdk;
  final Creative creative;

  @override
  State<ManualCarousel> createState() => _ManualCarouselState();
}

class _ManualCarouselState extends State<ManualCarousel> {
  final _controller = PageController();
  int _current = 0; // the slide on screen now: the last one reported
  bool _shown = false;

  List<Slide> get _slides => widget.creative.slides;

  @override
  void initState() {
    super.initState();
    // First show: call this when your visibility rule passes for the Carousel
    // (50% of it on screen for one continuous second). A view, not a move.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _carouselBecameVisible());
  }

  void _carouselBecameVisible() {
    if (_shown) return;
    _shown = true;
    widget.sdk.fireImpression(widget.creative.tracking);
    widget.sdk.trackSlideView(_slides[_current]);
  }

  // The pager came to rest: after a drag, a fling, an arrow or a dot.
  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollEndNotification && notification.depth == 0) {
      _settle();
    }
    return false;
  }

  /// The one place a move is reported: once, after the page settled.
  void _settle() {
    final page = _controller.page;
    // A touch that stops a moving pager ends a scroll between two pages: not a move.
    if (page == null || (page - page.round()).abs() > 0.01) return;
    final index = page.round();
    if (index == _current || index < 0 || index >= _slides.length) return;
    setState(() => _current = index);
    widget.sdk.trackSlideChange(_slides[index], SlideChange.user);
  }

  // Arrows and dots: the user asked for a page. The scroll ends in a
  // ScrollEndNotification, which reports it.
  void _goTo(int index) {
    if (index < 0 || index >= _slides.length) return;
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  // A tap on a slide: open its destination, then record the click.
  Future<void> _open(Slide slide) async {
    final link = _text(slide, 'destination_url');
    if (link == null) return;
    if (await launchUrl(Uri.parse(link))) {
      widget.sdk.trackSlideClick(slide, widget.creative); // never fireClick
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 220,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: PageView.builder(
              controller: _controller,
              itemCount: _slides.length,
              itemBuilder: (context, index) {
                final slide = _slides[index];
                final image = _text(slide, 'image');
                final headline = _text(slide, 'headline');
                return GestureDetector(
                  key: ValueKey(slide.slideId),
                  onTap: () => _open(slide),
                  child: Column(
                    children: [
                      if (image != null) Expanded(child: Image.network(image)),
                      if (headline != null) Text(headline),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              onPressed: () => _goTo(_current - 1),
            ),
            for (var i = 0; i < _slides.length; i++)
              GestureDetector(
                onTap: () => _goTo(i),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    i == _current ? Icons.circle : Icons.circle_outlined,
                    size: 10,
                  ),
                ),
              ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _goTo(_current + 1),
            ),
          ],
        ),
      ],
    );
  }
}
```

Call `_carouselBecameVisible()` from the visibility check you already use for impressions if the
Carousel can start off screen; the example calls it after the first frame.

**One `State` per decision response.** `_shown`, `_current` and the `PageController` belong to the
response the widget was built for, and Flutter keeps a `State` when only its widget's `creative`
changes. When a new response replaces the Carousel, give the widget a key that changes with the
response, for example `ManualCarousel(key: ValueKey(requestCount), sdk: sdk, creative: creative)`
with a counter your app increments for each response. Flutter then builds a fresh `State`, which
starts at the first slide and reports its own impression and first view (and, for the automatic
example, disposes the old timer).

### Example: an automatic Carousel (`Timer.periodic`)

The same pager, moved by a timer. The timer marks its move automatic **before** it scrolls. A
`ScrollStartNotification` whose `dragDetails` is not null is a finger on the pager: that move is the
user's, and it pauses the timer until the page settles. The timer stops when the Carousel is not
visible (here: when the app leaves the foreground) and in `dispose`, so nothing moves, and nothing
is reported, unseen.

```dart
import 'dart:async';

import 'package:admoai/admoai.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

String? _text(Slide slide, String key) {
  final value = slide.contents.getContent(key)?.value;
  return value is String && value.isNotEmpty ? value : null;
}

/// A Carousel that plays by itself every few seconds, and that the user can still move.
class AutoPlayCarousel extends StatefulWidget {
  const AutoPlayCarousel({
    super.key,
    required this.sdk,
    required this.creative,
    this.interval = const Duration(seconds: 4),
  });

  final AdMoai sdk;
  final Creative creative;
  final Duration interval;

  @override
  State<AutoPlayCarousel> createState() => _AutoPlayCarouselState();
}

class _AutoPlayCarouselState extends State<AutoPlayCarousel>
    with WidgetsBindingObserver {
  final _controller = PageController();
  Timer? _timer;
  int _current = 0;
  bool _shown = false;
  bool _visible = true;

  /// Who started the scroll that is running now. A pager cannot tell you, so you remember it.
  bool _nextChangeIsAutomatic = false;

  List<Slide> get _slides => widget.creative.slides;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // First show: a view, not a move. Auto-play starts once the Carousel is visible.
    // Use your own visibility rule here if the Carousel can start off screen.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _carouselBecameVisible());
  }

  void _carouselBecameVisible() {
    if (_shown) return;
    _shown = true;
    widget.sdk.fireImpression(widget.creative.tracking);
    widget.sdk.trackSlideView(_slides[_current]);
    _startTimer();
  }

  // Not visible: stop the timer, so nothing moves (and nothing is reported) unseen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible && _shown) {
      _startTimer();
    } else {
      _stopTimer();
    }
  }

  // The timer advances: mark the move automatic BEFORE starting the scroll.
  // After the last slide it loops back to the first.
  void _advance() {
    if (_slides.length < 2 || !_controller.hasClients) return;
    _nextChangeIsAutomatic = true;
    _controller.animateToPage(
      (_current + 1) % _slides.length,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // The user's finger is on the Carousel during auto-play: that move is the user's.
      // Pause while the finger is down, and restart the countdown when the page settles.
      _nextChangeIsAutomatic = false;
      _stopTimer();
    } else if (notification is ScrollEndNotification) {
      _settle();
      _startTimer();
    }
    return false;
  }

  /// The one place a move is reported: once, after the page settled.
  void _settle() {
    final page = _controller.page;
    // A touch that stops a moving pager ends a scroll between two pages: not a move yet.
    if (page == null || (page - page.round()).abs() > 0.01) return;
    // Anything not started by the timer is the user's.
    final change =
        _nextChangeIsAutomatic ? SlideChange.automatic : SlideChange.user;
    _nextChangeIsAutomatic = false;
    final index = page.round();
    if (index == _current || index < 0 || index >= _slides.length) return;
    setState(() => _current = index);
    widget.sdk.trackSlideChange(_slides[index], change);
  }

  void _startTimer() {
    _stopTimer();
    if (!_visible) return;
    _timer = Timer.periodic(widget.interval, (_) => _advance());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _open(Slide slide) async {
    final link = _text(slide, 'destination_url');
    if (link == null) return;
    _stopTimer(); // the user is leaving for the destination
    final opened = await launchUrl(Uri.parse(link));
    if (!mounted) return; // gone while the destination opened: never restart its timer
    if (opened) {
      widget.sdk.trackSlideClick(slide, widget.creative);
    } else {
      _startTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 220,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: PageView.builder(
          controller: _controller,
          itemCount: _slides.length,
          itemBuilder: (context, index) {
            final slide = _slides[index];
            final image = _text(slide, 'image');
            final headline = _text(slide, 'headline');
            return GestureDetector(
              key: ValueKey(slide.slideId),
              onTap: () => _open(slide),
              child: Column(
                children: [
                  if (image != null) Expanded(child: Image.network(image)),
                  if (headline != null) Text(headline),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
```

Arrows and dots on an automatic Carousel are the user's: leave `_nextChangeIsAutomatic` false and
call `animateToPage`, exactly as in the manual example.

### What not to do

- **Do not call `trackSlideChange` from `PageView.onPageChanged`**, from a scroll listener on every
  frame, or from any per-frame callback. `onPageChanged` fires halfway through a drag. Report the
  settled page only.
- **Do not call it before the page settles.** A drag that snaps back is not a move.
- **Do not call `trackSlideView` and `trackSlideChange` for the same move.** `trackSlideChange`
  already sends the view.
- **Do not report the first slide on first show as a move.** It is a view: `trackSlideView`.
- **Do not report a user's arrow or dot tap as `SlideChange.automatic`**, and do not report your
  timer's move as `SlideChange.user`. The two are recorded apart. Reporting one as the other
  makes the record wrong, and it cannot be corrected afterwards.
- **Do not keep the timer running while the Carousel is off screen**, and cancel it in `dispose`.
- **Do not call `fireClick` for a Carousel.** A Carousel has no creative-level click: it sends
  nothing. Use `trackSlideClick`.

### Clicks

`trackSlideClick` records the slide's view first if it was not sent yet, then the slide's `default`
click, then the creative's third-party click trackers once for that tap. Call it only when the
destination actually opened (see the examples). Each tap sends its own click, so a slide tapped
twice has one view and two clicks.

### Once per response, and what is billed

- **A slide's view, its `slide_swipe` and its `slide_auto_swipe` are each sent at most once for each
  decision response.** Moving back, looping, or redrawing sends nothing more. A slide the user
  reaches by hand and later again by the timer records one of each. A new response carries new
  signed URLs and counts again.
- **Views and swipes are never billed** and never fire a third-party tracker. The impression and the
  slide clicks are billed as the line item says.

### Older engines

A response from an engine that does not send `slide_swipe` or `slide_auto_swipe` yet is handled for
you: `trackSlideChange` sends the slide's view and nothing else, and never throws. You do not need
to check the engine version or branch on it.

### Upgrading from an app that only calls `trackSlideView`

Nothing breaks: an app that calls `trackSlideView` on every slide keeps working and keeps recording
views, and records no swipes. To report swipes, replace the `trackSlideView` call you make when the
pager settles on a new slide with `trackSlideChange(slide, change)`, and keep `trackSlideView` for
the first slide on first show.

## Tap-to-expand

Tap-to-expand is a small teaser that the user can open into a larger view. The format key is
`expandable_banner`, the template style is `expandable`, and it needs `apiVersion: "2025-11-01"`.

### Content keys

| Key | Type | Required |
|---|---|---|
| `teaser_image` | image | Yes |
| `expanded_image` | image | Yes |
| `destination_url` | url | Yes |
| `teaser_headline` | text | No |
| `headline` | text | No |
| `supporting_text` | text | No |
| `cta_text` | text | No |
| `disclaimer` | text | No |

`teaser_image` and `teaser_headline` belong to the compact state. `expanded_image`, `headline`,
`supporting_text`, `cta_text` and `disclaimer` belong to the expanded state. Both states arrive in
the same creative.

### How to render it

1. Show the teaser in the compact state, with `teaser_image` and `teaser_headline` when present.
2. When the user taps the teaser, expand to the larger view with the expanded keys.
3. Give the user a way to close the expanded view.
4. Open `destination_url` only when the user taps the call to action or the expanded content, never
   when they expand.

You choose how the expansion looks and animates.

### Tracking

| Event | When | Call |
|---|---|---|
| Impression | The teaser is on screen. | `sdk.fireImpression(creative.tracking)` |
| Expand | The ad actually expanded. | `sdk.fireExpand(creative.tracking)` |
| Close | The expanded view actually closed. | `sdk.fireClose(creative.tracking)` |
| Click | The user taps through and the destination opens. | `sdk.fireClick(creative.tracking)` |

**Expanding is not a click.** `fireExpand` and `fireClose` are custom events (`expand`, `close`).
They send no click and are never billed as one. Only `fireClick` records a click, and only when the
destination opens. Call `fireExpand` and `fireClose` when the state has really changed, not when a
gesture starts that may be cancelled. Admoai counts at most one expand and one close for each
served ad, so a second call does no harm.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class TapToExpandAd extends StatefulWidget {
  const TapToExpandAd({
    super.key,
    required this.creative,
    required this.sdk,
    this.expandedExtra,                                      // room for fields an operator adds
  });
  final Creative creative;
  final AdMoai sdk;
  final List<Widget>? expandedExtra;

  @override
  State<TapToExpandAd> createState() => _TapToExpandAdState();
}

class _TapToExpandAdState extends State<TapToExpandAd> {
  bool _expanded = false;
  String? _impressionFor;

  @override
  void initState() {
    super.initState();
    _scheduleImpression();
  }

  @override
  void didUpdateWidget(TapToExpandAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creative.responseId != widget.creative.responseId) {
      _expanded = false;                                     // never inherit the last ad's state
      _scheduleImpression();
    }
  }

  // Your visibility callback: replace the post-frame callback with your own rule.
  void _scheduleImpression() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final creative = widget.creative;
      final c = creative.contents;
      if (!mounted ||
          c.text('teaser_image') == null ||
          c.text('expanded_image') == null ||
          c.text('destination_url') == null) {
        return;
      }
      if (_impressionFor == creative.responseId) return;     // once for each served ad
      _impressionFor = creative.responseId;
      widget.sdk.fireImpression(creative.tracking);
    });
  }

  // Opens the destination; the click is recorded for the ad that was opened.
  Future<void> _open(String destination) async {
    final creative = widget.creative, sdk = widget.sdk;
    if (await launchUrl(Uri.parse(destination))) {           // only when it opened
      sdk.fireClick(creative.tracking);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.creative.contents;
    final teaser = c.text('teaser_image');
    final expandedImage = c.text('expanded_image');
    final destination = c.text('destination_url');
    if (teaser == null || expandedImage == null || destination == null) {
      return const SizedBox.shrink();
    }

    if (!_expanded) {
      final title = c.text('teaser_headline');
      return GestureDetector(
        onTap: () {
          setState(() => _expanded = true);
          widget.sdk.fireExpand(widget.creative.tracking);   // the view is now expanded
        },
        child: Column(children: [
          Image.network(teaser, height: 100, width: double.infinity, fit: BoxFit.cover),
          if (title != null) Text(title),
        ]),
      );
    }

    final headline = c.text('headline');
    final body = c.text('supporting_text');
    final cta = c.text('cta_text');
    final disclaimer = c.text('disclaimer');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // The expanded content opens the destination, so it works without cta_text.
      GestureDetector(
        onTap: () => _open(destination),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Image.network(expandedImage, width: double.infinity, fit: BoxFit.contain),
          if (headline != null) Text(headline),
          if (body != null) Text(body),
          ...?widget.expandedExtra,
        ]),
      ),
      if (cta != null)
        ElevatedButton(onPressed: () => _open(destination), child: Text(cta)),
      if (disclaimer != null) Text(disclaimer),
      TextButton(
        onPressed: () {
          setState(() => _expanded = false);
          widget.sdk.fireClose(widget.creative.tracking);    // the view is now closed
        },
        child: const Text('Close'),
      ),
    ]);
  }
}
```

Fire the impression when the teaser is first on screen, not while you build the widget. The
expanded content opens the destination too, so an ad without `cta_text` can still be opened.

## Branded Assets

Branded Assets is a transparent branded image that your app places in its own interface. The
first use is a vehicle marker on a map. It needs `apiVersion: "2025-11-01"`.

### Reading the asset

`creative.metadata?.assetContext` says what the asset is for: `vehicle_marker`. Treat an
unknown value as an asset you do not place.

The contents are read with the same lookup as any other key (the `text` helper is in
[Admoai standard formats](#optional-content-absent-means-not-set)):

| Key | Type | Required | Use |
|---|---|---|---|
| `branded_image` | image | Yes | Draw it where your interface needs the asset. It has transparency. |
| `accessible_label` | text | No | The image's accessibility label, when present. |
| `destination_url` | url | No | Where the asset leads, if anywhere. |

When `destination_url` is absent, the asset can be tapped but goes nowhere: do not show a button
that opens nothing.

### Tracking Branded Assets

| Event | When | Call |
|---|---|---|
| Impression | The asset is on screen. | `sdk.fireImpression(creative.tracking)` |
| Asset tap | The user tapped the asset. | `sdk.fireAssetTap(creative.tracking)` |
| Click | The user opens the destination. | `sdk.fireClick(creative.tracking)` |

**An asset tap is not a click.** `fireAssetTap` is a custom event; it sends no click and is
never billed as one. AdMoai counts at most one asset tap per served ad. When a tap opens the
destination straight away, call `fireAssetTap` and then `fireClick`. When a tap only shows your
own detail view, call `fireClick` later, only if the user opens the destination. Without a
destination there is no click tracker, and `fireClick` sends nothing.

```dart
void placeAsset(Creative creative) {
  if (creative.metadata?.assetContext != 'vehicle_marker') return;
  addVehicleMarker(
    image: creative.contents.text('branded_image'),
    semanticLabel: creative.contents.text('accessible_label'),
  );
}

// The user tapped the asset.
void onAssetTapped(Creative creative) {
  sdk.fireAssetTap(creative.tracking);                    // not a click
  showAssetDetail(creative);                              // what your interface does for a tap
}

// The user chose to open the destination, for example from the detail view.
Future<void> onDestinationChosen(Creative creative) async {
  final url = creative.contents.text('destination_url');
  if (url == null) return;                                // no destination, no click
  if (await launchUrl(Uri.parse(url))) {                  // url_launcher package
    sdk.fireClick(creative.tracking);
  }
}

// From your visibility callback, once the asset is on screen.
void assetBecameVisible(Creative creative) {
  sdk.fireImpression(creative.tracking);
}
```

## Standard Video

Standard Video is a video with a poster image and optional text. The format key is
`standard_video`, it has one style (`default`), and it needs `apiVersion: "2025-11-01"`. It is
delivered as JSON video, so everything in [Video Ad Support](#video-ad-support) and
[Video Tracking Events](#video-tracking-events) applies; this section lists only what the standard
adds. There is no VAST.

- `creative.metadata?.format` is `video` and `creative.delivery` is `json`. The file URL is in `video_asset`.
- The ad is never skippable: the response has no skippable setting and no skip offset. Add no skip control and fire no skip event.

| Key | Type | Required |
|---|---|---|
| `video_asset` | video | Yes |
| `poster_image` | image | Yes |
| `brand_logo` | image | No |
| `headline` | text | No |
| `supporting_text` | text | No |
| `cta_text` | text | No |
| `destination_url` | url | No |
| `disclaimer` | text | No |

`creative.metadata?.duration` and `aspectRatio` can also be present. Show `poster_image` first. If the
video cannot load or play, keep showing it instead of a black view, and fire only the events that
really happened.

| Event | When | Call |
|---|---|---|
| Impression | The ad is on screen, before playback starts. | `sdk.fireImpression(creative.tracking)` |
| `start`, `first_quartile`, `midpoint`, `third_quartile` | Playback reaches 0%, 25%, 50%, 75%. | `sdk.fireVideoEvent(creative.tracking, "<key>")` |
| `complete` | 98% played. | `sdk.fireVideoEvent(creative.tracking, "complete")` |
| Click | The user taps and the destination opens. | `sdk.fireClick(creative.tracking)` |

**No click without a destination.** When `destination_url` is absent the creative has no click
tracker: show no tappable call to action, and `fireClick` sends nothing. Admoai stores the events as
you send them and adds no `start` or quartile for you.

The example plays the file with the `video_player` package.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

class StandardVideoAd extends StatefulWidget {
  const StandardVideoAd({super.key, required this.creative, required this.sdk});
  final Creative creative;
  final AdMoai sdk;

  @override
  State<StandardVideoAd> createState() => _StandardVideoAdState();
}

class _StandardVideoAdState extends State<StandardVideoAd> {
  VideoPlayerController? _player;
  var _fired = <String>{};
  String? _impressionFor;
  static const _steps = <String, double>{
    'start': 0.0, 'first_quartile': 0.25, 'midpoint': 0.5,
    'third_quartile': 0.75, 'complete': 0.98,
  };

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void didUpdateWidget(StandardVideoAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creative.responseId != widget.creative.responseId) {
      _end();                                                // drop the old ad's player and events
      _fired = <String>{};
      _begin();
    }
  }

  void _begin() {
    final creative = widget.creative, sdk = widget.sdk;      // this ad, even if the parent swaps it
    final video = creative.contents.text('video_asset');
    if (video == null || creative.contents.text('poster_image') == null) return;
    // Your visibility callback: replace the post-frame callback with your own rule.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || widget.creative.responseId != creative.responseId) return;
      if (_impressionFor != creative.responseId) {
        _impressionFor = creative.responseId;                // once for each served ad
        sdk.fireImpression(creative.tracking);               // before playback
      }
      final player = VideoPlayerController.networkUrl(Uri.parse(video));
      _player = player;
      player.addListener(() => _onProgress(player, creative, sdk));
      try {
        await player.initialize();
        await player.play();
        if (mounted) setState(() {});
      } catch (_) {
        // Playback failed: the poster stays, and no playback event is sent.
      }
    });
  }

  void _end() {
    _player?.dispose();
    _player = null;
  }

  void _onProgress(VideoPlayerController player, Creative creative, AdMoai sdk) {
    if (player != _player) return;                           // an old ad's player
    final value = player.value;
    if (value.duration.inMilliseconds == 0) return;
    // Playback reached the end: the last update can arrive with isPlaying false, so check this
    // first. Every point before the end was played through, so report any that were missed.
    final progress = value.isCompleted
        ? 1.0
        : value.position.inMilliseconds / value.duration.inMilliseconds;
    if (!value.isCompleted && !value.isPlaying) return;      // paused: not playback
    _steps.forEach((key, threshold) {
      if (progress >= threshold && _fired.add(key)) {
        sdk.fireVideoEvent(creative.tracking, key);
      }
    });
  }

  @override
  void dispose() {
    _end();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final creative = widget.creative;
    final c = creative.contents;
    final poster = c.text('poster_image');
    if (poster == null || c.text('video_asset') == null) return const SizedBox.shrink();
    final destination = c.text('destination_url');           // null: no tap, no click
    final logo = c.text('brand_logo');                       // hide each optional element when null
    final headline = c.text('headline');
    final body = c.text('supporting_text');
    final cta = c.text('cta_text');
    final disclaimer = c.text('disclaimer');
    final player = _player;

    return GestureDetector(
      onTap: destination == null
          ? null
          : () async {
              final sdk = widget.sdk;                        // this ad, even if the parent swaps it
              if (await launchUrl(Uri.parse(destination))) {
                sdk.fireClick(creative.tracking);
              }
            },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(children: [
          Image.network(poster, width: double.infinity, fit: BoxFit.contain),   // also the fallback
          if (player != null && player.value.isInitialized)
            AspectRatio(aspectRatio: player.value.aspectRatio, child: VideoPlayer(player)),
        ]),
        if (logo != null) Image.network(logo, height: 24),
        if (headline != null) Text(headline),
        if (body != null) Text(body),
        if (cta != null && destination != null) Text(cta),
        if (disclaimer != null) Text(disclaimer),
      ]),
    );
  }
}
```

## Save to Wallet

A Save to Wallet ad is an ordinary native creative whose tap leads to a pass, such as a voucher, that
the viewer can keep in the wallet of their phone. The format key is `save_to_wallet`. It needs
`apiVersion: "2025-11-01"`, and your app must declare that it shows these ads.

**There is no wallet code in the SDK or in your app**: no wallet package, entitlement or permission.
Your app draws the creative and opens one link in the system browser. Admoai prepares the pass, and
counts who saved it: your app reports nothing about it.

### Step 1: declare it

Call `sdk.enableSaveToWallet()` once, after `AdMoai.initialize`.

- Without the declaration, this app is never served a Save to Wallet ad; the placement's other ads
  serve as usual. Updating the SDK alone never declares it.
- `sdk.saveToWalletEnabled` reads it back, and `sdk.disableSaveToWallet()` withdraws it.
- It is separate from the Lead Generation and survey declarations. Declare any of them, or all.
- The request then lists `save_to_wallet` in `interactiveExperience.supportedTypes`.

### Step 2: draw the creative

| Key | Type | Always sent |
|---|---|---|
| `image` | image | Yes |
| `destination_url` | url | Yes |
| `brand_logo` | image | No |
| `headline` | text | No |
| `supporting_text` | text | No |
| `cta_text` | text | No |

`creative.template?.style` is `default`. Hide any element whose key is absent.

### Step 3: open the link in the system browser

| Event | When | Call |
|---|---|---|
| Impression | The ad is on screen. | `sdk.fireImpression(creative.tracking)` |
| Click | The user taps and the link opens. | `sdk.fireClick(creative.tracking)` |

`destination_url` is a private link, made for this viewer and this response:

- **Open it exactly as received, including the part after `#`.** Without that part no pass can be saved.
- **Open it in the system browser**, with `LaunchMode.externalApplication`. The default mode of
  `launchUrl` opens a web page inside your app on iOS, and a `WebView` cannot hand a pass to the wallet.
- **Only when the user taps.** Do not load, preview or check it beforehand.
- **Do not log it, store it or send it anywhere**, and add nothing to it.
- **It expires.** Show the creative of a recent response; do not keep one to show another day.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

/// Once, after `AdMoai.initialize`.
void declareSaveToWallet(AdMoai sdk) => sdk.enableSaveToWallet();

class SaveToWalletAd extends StatefulWidget {
  const SaveToWalletAd({super.key, required this.creative, required this.sdk});
  final Creative creative;
  final AdMoai sdk;

  @override
  State<SaveToWalletAd> createState() => _SaveToWalletAdState();
}

class _SaveToWalletAdState extends State<SaveToWalletAd> {
  String? _impressionFor;

  String? _text(String key) {
    final value = widget.creative.contents.getContent(key)?.value;
    return value is String && value.isNotEmpty ? value : null;
  }

  @override
  void initState() {
    super.initState();
    _reportWhenShown();
  }

  @override
  void didUpdateWidget(SaveToWalletAd oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reportWhenShown();                                      // a new ad in the same widget
  }

  // Replace the post-frame callback with your own visibility rule.
  void _reportWhenShown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _text('image') == null || _text('destination_url') == null) return;
      final tracking = widget.creative.tracking;
      final served = tracking.impressions?.firstOrNull?.url ?? ''; // new with every response
      if (_impressionFor == served) return;                  // once for each served ad
      _impressionFor = served;
      widget.sdk.fireImpression(tracking);
    });
  }

  Future<void> _open(String link) async {
    final creative = widget.creative, sdk = widget.sdk;      // this ad, even if the parent swaps it
    final opened = await launchUrl(
      Uri.parse(link),
      mode: LaunchMode.externalApplication,                  // the system browser
    );
    if (opened) sdk.fireClick(creative.tracking);            // only when it opened
  }

  @override
  Widget build(BuildContext context) {
    final image = _text('image'), link = _text('destination_url');
    if (image == null || link == null) return const SizedBox.shrink();
    final logo = _text('brand_logo');                        // hide when null
    final headline = _text('headline');
    final body = _text('supporting_text');
    final cta = _text('cta_text');

    return GestureDetector(
      onTap: () => _open(link),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Image.network(image, height: 220, width: double.infinity, fit: BoxFit.cover),
        if (logo != null) Image.network(logo, height: 24),
        if (headline != null) Text(headline),
        if (body != null) Text(body),
        if (cta != null) Text(cta),
      ]),
    );
  }
}
```

What the viewer sees after the tap: the browser opens a short Admoai page, and then the pass. If the
pass is no longer available, that page says so. Your app does nothing in either case.

In a [Journey](#journey-ads), this ad is a screen like any other: ask for the next one with the same
`sessionId` when your activity moves on, whether or not the viewer saved the pass.

## Templates based on a standard

An operator can create a template **based on** a standard and add fields of their own. The format
stays the standard's; the creative simply carries more keys. The response then has:

- every content key of the standard that is set, in the standard's order, and
- the operator's extra keys, after them.

The format key and version are the standard's, and `templateSource` is `based_on_standard`: a
derived Carousel reports `carousel`, a derived Tap-to-expand reports `expandable_banner`. The
standard's own keys and tracking events behave exactly as in its section above, and an extra key
never replaces a standard key. (`creative.template?.key` is the operator's template key, not the
standard's, so never choose a renderer from it.)

So your app should:

1. **Pick the renderer from `effectiveStandardFormatKey`**, as in [Detecting the format](#detecting-the-format), and render the standard part with that format's renderer.
2. **Read the extra keys by name** (`creative.contents.text('expanded_headline')`) and show the ones you know how to show. Extra keys use the same `key`, `type` and `value` shape as every other key; read `type` to decide how to show a value.
3. **Treat extra keys as optional**, unless your own template contract says otherwise.
4. **Ignore extra keys you do not know.** Do not fail, do not show an error and do not drop the ad.
5. **Leave custom tracking events alone** unless your app has a reason to fire one. Operators can add their own; fire one with `sdk.fireCustomEvent(creative.tracking, '<key>')` when the user does the matching action.

A template based on Sponsored Pin Locations works the same way: it reports `sponsored_pin_location`
and `creative.matchedPoints` carries the pins (see [Sponsored Pin Locations](#sponsored-pin-locations)), with the operator's extra keys in `creative.contents`.

### Worked example

An operator built the template `promo_expandable` on Tap-to-expand and added a text field
`expanded_headline` that should appear in the expanded view. The response contains the
Tap-to-expand keys that are set (the three required ones and any optional ones) followed by `expanded_headline`, with `effectiveStandardFormatKey` =
`expandable_banner` and `templateSource` = `based_on_standard`. `TapToExpandAd` is the widget from
[Tap-to-expand](#tap-to-expand); the extra key goes in its `expandedExtra` slot.

```dart
import 'package:admoai/admoai.dart';
import 'package:flutter/widgets.dart';

Widget adView(Creative creative, AdMoai sdk) {
  switch (creative.metadata?.effectiveStandardFormatKey) {
    case 'expandable_banner':
      // Standard part: the standard renderer. Extra part: read by name, shown only when set.
      final extra = creative.contents.text('expanded_headline');
      return TapToExpandAd(
        creative: creative,
        sdk: sdk,
        expandedExtra: [if (extra != null) Text(extra)],
      );
    default:
      return const SizedBox.shrink();                        // nothing to render: no widget, no event
  }
}
```

Because the format key is the standard's, the same case renders the plain standard Tap-to-expand
(no `expanded_headline`, so the extra widget is simply absent) and every operator template based
on it.

## Request Builder

The `DecisionRequestBuilder` provides a fluent API:

```dart
final request = sdk.createRequestBuilder()
    .addPlacement(key: "home")
    .addPlacement(key: "promotions", format: Format.native)
    
    .setUserId("user_123")
    .setUserIp("203.0.113.1")
    .setUserTimezone("America/New_York")
    .setUserConsent(Consent(gdpr: true))
    
    .addGeoTargeting(2643743)
    .addLocationTargeting(latitude: 37.7749, longitude: -122.4194)
    .addCustomTargeting(key: "category", value: "news")
    
    .disableAppCollection()
    .disableDeviceCollection()
    
    .build();
```

`clearAll()` resets a builder for reuse: it drops placements, targeting and user, stops automatic
app and device collection, and clears `journeyOpt`. It deliberately **keeps** the sticky
`sessionId` — that is session-scoped state, not per-request state, so a journey survives a builder
reset. Call `clearSessionId()` to drop it explicitly.

---

## Audience signals

Audience signals are eight standard attributes you already know about your user (age bracket,
subscription state, how many activities they completed, ...). The SDK sends them through `targeting.custom`, and
the engine matches them against Ads that were authored with **Standard presets** in the Ad
Manager. You compute the values; the SDK never derives or infers them.

> **Requires `apiVersion: '2025-11-01'`** in `SDKConfig` for the audience to be recorded as
> dimensions in reporting and tracking. On the default route the values are validated and matched,
> but they are **not** recorded as audience dimensions.
>
> **Requires Audience Signals enabled on your workspace.** A workspace without it refuses the
> request, so it gets no ad:
>
> - Standard keys or publisher segments: HTTP 422, code 10028, thrown as `ValidationError`.
> - Device `carrier` or `category`: HTTP 400, code 10009 ("The body contains an unknown field"),
>   thrown as `ClientError`. This includes values you set by hand with `setDeviceConfig`, which are
>   sent even without `collectDeviceSignals: true`.

| Wire key | Dart setter | Enum | Wire values |
|----------|-------------|------|-------------|
| `age_group` | `setAgeGroup` | `AgeGroup` | `under18` = `under_18`, `age18To24` = `18_24`, `age25To34` = `25_34`, `age35To44` = `35_44`, `age45To54` = `45_54`, `age55To64` = `55_64`, `age65Plus` = `65_plus` |
| `gender` | `setGender` | `Gender` | `female`, `male`, `other`, `preferNotToSay` = `prefer_not_to_say` |
| `account_type` | `setAccountType` | `AccountType` | `personal`, `business`, `family`, `student`, `other` |
| `subscription_status` | `setSubscriptionStatus` | `SubscriptionStatus` | `none`, `trial`, `active`, `paused`, `expired` |
| `account_tenure` | `setAccountTenure` | `AccountTenure` | `days0To30` = `0_30d`, `days31To90` = `31_90d`, `days91To365` = `91_365d`, `days366Plus` = `366d_plus` |
| `activity_frequency_30d` | `setActivityFrequency30d` | `ActivityFrequency30d` | `zero` = `"0"`, `times1To2` = `1_2`, `times3To9` = `3_9`, `times10Plus` = `10_plus` |
| `last_activity_recency` | `setLastActivityRecency` | `LastActivityRecency` | `never`, `days0To7` = `0_7d`, `days8To30` = `8_30d`, `days31To90` = `31_90d`, `days91Plus` = `91d_plus` |
| `publisher_segments` | `setPublisherSegments` | `List<String>` | your own segment codes (see below) |

```dart
final request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'home')
    .setAgeGroup(AgeGroup.age25To34)
    .setGender(Gender.female)
    .setAccountType(AccountType.personal)
    .setSubscriptionStatus(SubscriptionStatus.active)
    .setAccountTenure(AccountTenure.days31To90)
    .setActivityFrequency30d(ActivityFrequency30d.zero)
    .setLastActivityRecency(LastActivityRecency.days31To90)
    .setPublisherSegments(['airport_commuter', 'high_value'])
    .build();

final response = await sdk.requestAds(request);
// targeting.custom on the wire:
//   {"key": "age_group", "value": "25_34"}
//   {"key": "gender", "value": "female"}
//   {"key": "account_type", "value": "personal"}
//   {"key": "subscription_status", "value": "active"}
//   {"key": "account_tenure", "value": "31_90d"}
//   {"key": "activity_frequency_30d", "value": "0"}
//   {"key": "last_activity_recency", "value": "31_90d"}
//   {"key": "publisher_segments", "value": ["airport_commuter", "high_value"]}
```

Audience signals mix freely with your existing custom keys (`addCustomTargeting(key: 'category',
value: 'news')`). No aliases are translated: `25-34` is not `25_34`, and the engine rejects it. The one documented exception is `gender`, where `non-binary`, `non_binary` and `nonbinary` are read as `other` (see [What each value means](#what-each-value-means)).

### Rules

- **`"0"` is a string.** Every value is a string on the wire, including `ActivityFrequency30d.zero`.
- **The last setter wins per key.** Typed setters and `addCustomTargeting` share the same entry,
  so setting the same key twice leaves one value.
- **`null` removes a key**: `setAgeGroup(null)` drops `age_group`. A missing key means "no
  assertion"; the SDK never invents a value.
- **Unknown means not sent.** If you do not know a value, leave the setter unset or pass `null`.
  Never guess a bucket and never use a "none" value as a default for missing data.
- **Publisher segments have their own rules** (code format and length, the 20-code cap,
  duplicates, registration): see [Publisher segments](#publisher-segments).

### Publisher segments

Publisher segments are audiences you define and own (`airport_commuter`, `beach_goer`). You
register each code in the Ad Manager, then send the codes a user belongs to. An Ad targeting
segments is served when the request carries **any one** of its codes.

| Step | Call | On the wire |
|------|------|-------------|
| Set | `setPublisherSegments(['airport_commuter', 'beach_goer'])` | `{"key": "publisher_segments", "value": ["airport_commuter", "beach_goer"]}` |
| Clear | `setPublisherSegments(null)` or `setPublisherSegments([])` | no `publisher_segments` entry: the request asserts no segment |
| Reset | a new `createRequestBuilder()` | a fresh request with no segments; placements and the automatic `device` and `app` objects are as on any new request |

Segments live on the request builder, not on the SDK: each request sends exactly the codes
you set on it. Do not use the builder's `clearAll()` to drop segments: it also removes the
placements and turns off the `device` and `app` objects for that request.

- **A code matches `^[a-zA-Z0-9_]{1,32}$`: 1 to 32 letters, digits and underscores.** The SDK
  checks the character set only (`^[a-zA-Z0-9_]+$`): any other character throws `ArgumentError`
  and leaves the builder unchanged. The engine checks the length: the Ad Manager does not
  register a code longer than 32 characters, so the engine refuses one (422, code 10029).
- **Always an array**, even for a single code. Codes are sent as given: not trimmed, not
  case-folded.
- **At most 20 codes per request.** The engine refuses a longer list (422, code 10076) instead of
  truncating it, so the request gets no ad. Send the 20 most relevant codes.
- **Each code once.** `setPublisherSegments` drops duplicates for you. A raw
  `addCustomTargeting(key: 'publisher_segments', value: [...])` list is sent as given, and the
  engine refuses a repeated code (422, code 10073).
- **Register before you send.** An unregistered code is refused (422, code 10029). An archived
  code keeps matching.

### Request examples

One example per audience surface. Each matches a scenario every AdMoai SDK runs against a real
engine (`@admoai/sdk-scenarios` 3.1.0; the ids are in brackets).

**Standard attributes** (AS1): an Ad targeting `age_group` 25-34 is served.

```dart
final request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'home')
    .setAgeGroup(AgeGroup.age25To34)
    .setActivityFrequency30d(ActivityFrequency30d.zero)
    .build();
// targeting.custom: [{"key": "age_group", "value": "25_34"},
//                    {"key": "activity_frequency_30d", "value": "0"}]
```

**Publisher segments** (AS9, AS10): an Ad targeting `airport_commuter` is served for either list.
`['beach_goer']` alone (AS11), or no segments (AS12), gets no ad.

```dart
final request = sdk
    .createRequestBuilder()
    .addPlacement(key: 'home')
    .setPublisherSegments(['airport_commuter', 'beach_goer'])
    .build();
// targeting.custom: [{"key": "publisher_segments", "value": ["airport_commuter", "beach_goer"]}]
```

**Device** (AS6, AS7, AS8): carrier and category never change which Ad is served. A tablet whose
carrier reads `wifi` (sent as no carrier) and a request with no device values are served the same way.

```dart
sdk.setDeviceConfig(carrier: 'Example Mobile', category: DeviceCategory.phone);
final request = sdk.createRequestBuilder().addPlacement(key: 'home').build();
// device: {..., "carrier": "Example Mobile", "category": "phone"}
```

### When the engine refuses a request

A refused request gets no ad. The typed setters prevent most of these. Code 10028 and the 422
codes below throw a `ValidationError`; code 10009 throws a `ClientError`. Both carry the engine's
entries in `errors`, each with a `code` and a `message`.

| Code | HTTP | Thrown as | Cause | Scenario |
|------|------|-----------|-------|----------|
| 10028 | 422 | `ValidationError` | Standard keys or publisher segments sent to a workspace without Audience Signals | |
| 10009 | 400 | `ClientError` | Device `carrier` or `category` sent to a workspace without Audience Signals ("The body contains an unknown field"), including values set by hand | |
| 10029 | 422 | `ValidationError` | A value outside the catalog (`25-34` instead of `25_34`), a malformed segment code (`airport-commuter`), or a segment code the workspace has not registered | AS5, AS18, AS14 |
| 10030 | 422 | `ValidationError` | A list for a single-value key (`age_group`), or a string for `publisher_segments` | AS15, AS16 |
| 10073 | 422 | `ValidationError` | The same segment code twice in a raw custom list | AS13 |
| 10076 | 422 | `ValidationError` | More than 20 segment codes | AS17 |

```dart
try {
  final response = await sdk.requestAds(request);
} on ValidationError catch (e) {
  // 422: the code is in e.errors, for example e.errors.first.code == 10028.
  for (final error in e.errors) {
    print('${error.code}: ${error.message}');
  }
} on ClientError catch (e) {
  // 400, 404, 429 and the other mapped 4xx: e.errors may be empty.
  if (e.status == HTTPStatus.badRequest) {
    for (final error in e.errors) {
      print('${error.code}: ${error.message}'); // 10009 for device values
    }
  }
}
```

### What each value means

You compute the values from your own data; the SDK never derives them. In every row, if you do not
know the value, do not send the key.

| Key | Value | Meaning |
|-----|-------|---------|
| `age_group` | all | Age in completed years. `under18` means below 18. |
| `gender` | `preferNotToSay` | The user's recorded choice. Never a default for missing data. |
| `gender` | `other` | A stated gender outside `female` and `male`. An app that already sends `gender` through `addCustomTargeting` may keep sending `non-binary`, `non_binary` or `nonbinary`: the engine reads these three spellings as `other` (targeting and reporting). The enum offers only the four values. |
| `account_type` | `other` | A known account type outside the four named ones. |
| `subscription_status` | `none` | Known: no current or previous subscription. |
| `account_tenure` | all | Age of the user's account with you. Not the age of the app install or the SDK install. |
| `activity_frequency_30d` | all | Completed activities in the trailing 30 x 24 hours. An activity is one completed use of your service (a ride, a parking session, a ticket, a rental). A booking that was not used does not count. Cancelled, failed or only-booked activities do not count. |
| `activity_frequency_30d` | `zero` | Known: zero completed activities in the window. |
| `last_activity_recency` | all | Elapsed days since the last completed activity: completed 24-hour periods between UTC instants. |
| `last_activity_recency` | `never` | Known: no activity was ever completed. |

Choose the account context (the selected profile, the relevant subscription) yourself. If you
cannot pick one reliably, omit the field or use publisher segments. Register every segment code in
the Ad Manager before sending it.

## Device

By default the SDK collects a `device` object (id, model, manufacturer, OS, timezone, language).
Two coarse fields can be added. They are not targetable in V1: they are recorded for reporting,
and ads cannot target them yet.

| Field | Meaning |
|-------|---------|
| `carrier` | The registered mobile operator of the default data subscription. Never the Wi-Fi provider. |
| `category` | `DeviceCategory.phone`, `.tablet` or `.other` (a positively identified different class: TV, watch, automotive hardware, desktop). |

**Both are opt-in.** The default SDK never sends them. A workspace without audience signals
enabled rejects a request that carries them, so turn collection on only once your workspace has
audience signals. On a workspace without it, the engine answers HTTP 400, code 10009, and
`requestAds` throws a `ClientError` with `status == HTTPStatus.badRequest` and the entry in
`e.errors`. Values set by hand with `setDeviceConfig` are sent without the flag, so they get the
same answer:

```dart
final sdk = await AdMoai.initialize(
  config: SDKConfig(
    baseUrl: 'https://api.admoai.com',
    apiVersion: '2025-11-01',
    collectDeviceSignals: true, // read carrier and category from the device
  ),
);

// Or set them by hand (sent with or without collectDeviceSignals).
sdk.setDeviceConfig(carrier: 'Example Mobile', category: DeviceCategory.tablet);
```

What the request carries:

| Your app | `carrier` / `category` sent |
|----------|-----------------------------|
| Default SDK (`collectDeviceSignals` off), nothing set by hand | Absent. The request is exactly what it was before audience signals. |
| `collectDeviceSignals: true` | The values read from the device, through the SDK's platform channel to native Android and iOS code. A value the device cannot provide (a carrier on iOS, or on a device with no SIM) is absent. |
| `setDeviceConfig(carrier:, category:)` | Your value, with or without the flag. |
| After `sdk.clearDeviceConfig()` | Absent in requests built after the clear, until `await sdk.resetDeviceConfig()`, unless set again by hand with `setDeviceConfig`. A request built before the clear keeps the carrier and category it was built with. |

- Manual `setDeviceConfig(carrier:, category:)` values override the collected ones.
- Carriers are normalised: trimmed, and empty, `--`, `unknown`, `wifi` and `wi-fi`
  (case-insensitive) are treated as absent.
- `disableDeviceCollection()` on a builder omits the whole device object, manual values included.
- `sdk.clearDeviceConfig()` stops automatic collection; `await sdk.resetDeviceConfig()` resumes it.

| Platform | `carrier` | `category` |
|----------|-----------|------------|
| Android | Registered operator of the default data subscription. Android 7+ (API 24+), no new permission. | TV, watch, automotive or PC hardware, or a TV or watch UI mode, is `other`; a phone or tablet docked in car or desk mode keeps its class. Otherwise the smallest width of the full display decides: under 600 dp is `phone`, 600 dp or more is `tablet`. It is the device, not the app window, so rotation and split-screen do not change it. If the display cannot be read, `category` is absent. |
| iOS | Never sent: Apple returns static placeholder values since iOS 16.4. | From the device idiom. An iPhone-only app running on an iPad reports `phone`; Mac, Catalyst and Vision report `other`. |
| Other hosts | Absent | Absent |

The values are read at initialization and on `resetDeviceConfig()`, and refreshed by `requestAds`
within 300 ms, falling back to the last value read. `getHttpRequest` uses the value available when
it builds the request.

The SDK is now a Flutter plugin with native code for Android and iOS. It needs no new permissions
and raises no minimum versions.

## Response Structure

```
APIResponse<DecisionResponse>
├── response: http.Response
├── body: APIResponseBody<DecisionResponse>
│   ├── success: bool
│   ├── data: List<Decision>?
│   │   └── Decision
│   │       ├── placement: String
│   │       └── creatives: List<Creative>?          // null or [] ⇒ no ad
│   │           └── Creative
│   │               ├── contents: List<Content>
│   │               ├── advertiser: Advertiser
│   │               ├── template: Template
│   │               ├── tracking: Tracking
│   │               │   ├── impressions: List<TrackingItem>?
│   │               │   ├── clicks: List<TrackingItem>?
│   │               │   ├── custom: List<TrackingItem>?
│   │               │   ├── videoEvents: List<TrackingItem>?
│   │               │   └── completions: List<TrackingItem>?   // Journey custom_event
│   │               ├── metadata: Metadata?
│   │               ├── delivery: String?           // json | vast_tag | vast_xml
│   │               ├── vast: VastData?
│   │               ├── journey: CreativeJourney?   // Journey serves only, else null
│   │               └── verificationScriptResources: List<VerificationScriptResource>?
│   ├── errors: List<AdMoaiError>?
│   └── warnings: List<AdMoaiWarning>?
└── rawBody: String?
```

---

## Open Measurement (OM)

The Admoai Flutter SDK surfaces third-party verification resources (e.g. IAS, DoubleVerify, Moat) returned by the decision engine, so publishers can plug them into their own OM integration.

**Important:** Admoai is not OM-certified and does **not** bundle the IAB OM SDK. The SDK only exposes the verification metadata — the publisher is responsible for loading the scripts into a verified, namespaced OM SDK in their app.

### Accessing verification resources

```dart
import 'package:admoai/admoai.dart';

response.body.data?.forEach((decision) {
  decision.creatives?.forEach((creative) {
    if (creative.hasOMVerification()) {
      final resources = creative.getVerificationResources()!;
      for (final r in resources) {
        // Pass r.vendorKey, r.scriptUrl, r.verificationParameters
        // to your OM SDK integration.
      }
    }
  });
});
```

### Integration paths

1. **Native OM SDK (IAB)** — Full control. Bundle the IAB-namespaced Open Measurement SDK into your app and pass each `VerificationScriptResource` to its `VerificationScriptResource` API. Publisher owns the namespace and the integration.
2. **Google IMA SDK** — IMA handles `<AdVerifications>` automatically when fed a VAST tag/XML. The verification resources are processed inside IMA; no extra wiring needed.
3. **Third-party players (e.g. JW Player)** — Commercial players ship with OM support; consult their docs for how to feed the verification metadata.

### VerificationScriptResource shape

| Field | Type | Description |
|---|---|---|
| `vendorKey` | `String` | Vendor identifier (e.g. `"ias"`, `"doubleverify"`). |
| `scriptUrl` | `String` | JavaScript URL the verification provider hosts. |
| `verificationParameters` | `String?` | Optional opaque parameters the SDK passes through unchanged. |

---

## Contributing

We welcome contributions! Please see our [Contributing Guidelines](CONTRIBUTING.md) for details on:

- How to submit Pull Requests
- Commit message conventions (Conventional Commits)
- Code style and testing requirements
- Development workflow

### Running the host app

The package is a plugin with native code, so there is no tracked example app (#85). Generate a
throwaway host app, not tracked, in `build/host_app`:

```bash
tool/host_app.sh [dir]      # default: build/host_app; an existing dir is recreated
cd build/host_app
flutter run --dart-define=ADMOAI_BASE_URL=<your decision engine URL>
```

Without the define, the app uses `http://10.0.2.2:8080`, the Android emulator's loopback to the
host machine.

Before pushing, run what CI runs:

```bash
tool/format.sh                      # dart format (CI: tool/format.sh --check)
flutter analyze --fatal-infos       # infos fail CI too
flutter test --exclude-tags "live || e2e"
```

## When the API check fails

`api/admoai.api.txt` is the package's public API, one symbol per line with its signature,
and CI (`Public API check`) fails when the code no longer matches it. That is deliberate: a
removed or changed public symbol breaks every integrator's build on their next
`flutter pub upgrade`, so the change has to appear as a diff in the PR.

1. Run `tool/api.sh` (needs `dart pub global activate dart_apitool 0.23.2`) and commit
   `api/admoai.api.txt`.
2. Read the diff; the CI log and job summary also classify each change. Only `+` lines (new
   API) is a minor bump. Any `-` or changed line (removed, renamed, a signature change) is
   **breaking**: the version in `pubspec.yaml` needs a major bump (a minor one while `0.x`),
   and the PR says what integrators must change.
3. If the surface changed by accident (a helper that should not be exported), fix the export
   instead of updating the baseline.

## Example App

The example app was removed on 2026-10-21: it had fallen behind the SDK's features. This README
is the reference integration, and [`example/example.md`](example/example.md) (pub.dev's
*Example* tab) shows the smallest complete one. The app's last version is kept under the git tag
`sample-app-archive`; to bring it back:

```bash
git fetch origin tag sample-app-archive
git checkout sample-app-archive -- example
```

## Documentation

For detailed documentation, please visit our [documentation site](https://docs.admoai.com).

## Support

- **Issues**: [GitHub Issues](https://github.com/admoai/admoai-flutter/issues)
- **Email**: support@admoai.com

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

**Built with ❤️ by the AdMoai Team**
