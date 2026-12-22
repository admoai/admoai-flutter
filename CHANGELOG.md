## Unreleased

### Added

- **Save to Wallet ads.** A native creative whose tap leads to a pass the viewer can keep in their phone's wallet. `AdMoai.enableSaveToWallet()`, `disableSaveToWallet()` and the read-back `saveToWalletEnabled` declare that your app shows them; without the declaration none is served. There is no wallet code: open the creative's `destination_url` as received, in the system browser, and fire its click. Read the README section "Save to Wallet" (needs `apiVersion: "2025-11-01"`).

## 0.11.0 - 2026-12-17

### Added

- **Carousel moves, the user's and automatic.** `AdMoai.trackSlideChange(slide, change)` reports that the Carousel moved to a slide and who moved it: `SlideChange.user` (a drag, a swipe, an arrow, a dot) sends `slide_swipe`, `SlideChange.automatic` (a move your app makes on its own, such as an auto-play timer; never a user's arrow or dot) sends `slide_auto_swipe`. It sends the slide's pending `slide_view` first, then the swipe, each once per slide per decision response; never billed, no third-party tracker. A slide from an older engine without the swipe tracker sends its view only. The README's Carousel section is now a guide with a manual and an automatic `PageView` example, compiled in CI.
- **Preference Collector surveys.** A survey ad is a native creative your app renders; on tap, the survey opens in the same secure web view as a Lead Generation form. Read the README section "Preference Collector surveys" (needs `apiVersion: "2025-11-01"`).
  - **Declare.** `AdMoai.enablePreferenceCollector()`, `disablePreferenceCollector()` and the read-back `preferenceCollectorEnabled`, separate from the Lead Generation opt-in. Requests then carry `interactiveExperience.supportedTypes`; without the declaration no survey is served or opened. The SDK warns once when surveys are declared without API version 2025-11-01.
  - **Decode.** `Creative.formExperience` is a `FormExperience` (type, formId, formInstanceId, preparedVersionId, expiresAt) for any form the SDK can open, a survey or a Lead Generation form. `FormExperienceType` is open: `leadGeneration`, `preferenceCollector`, and `wireName`. `Creative.interactiveExperience` is unchanged: a survey reads there as `UnsupportedInteractiveExperience`.
  - **Open.** `AdMoai.createFormController(creative, presentation:, host:)` opens any declared form type and returns the existing `LeadFormController`, or `null`; it never throws. A survey asks the app for no values.
  - **Completion.** `LeadFormSubmitted.responseId` carries the survey's receipt (the same value as `leadId`). A receipt of the wrong kind is refused.
  - **Events.** The SDK reports each survey step reached once per survey instance, from the address the survey page gives, never adding the step to it.

### Changed

- A website click the form reports before handing the link is now counted when the link is handed, as in the iOS and Android SDKs.
- `interactiveExperiencesEnabled` reads `false` on a device that cannot host the form, where requests already declared nothing.

### Fixed

- **An older API version is no longer silent.** An app that opts in to Lead Generation forms or declares surveys with an `apiVersion` older than `2025-11-01` is now warned, as it already was with none; the engine serves neither on an older version. The warnings use the same words as the iOS and Android SDKs.
- **A survey the viewer opened can be reopened after 15 minutes.** A new controller for a survey this SDK instance already opened is no longer ended as expired once the serve deadline (`expiresAt`, 15 minutes after the response) has passed. It loads, and the survey restores its saved answers while its session lasts, 60 minutes from the first open; the survey page says when the session has ended. A survey never opened still expires at its serve deadline, a Lead Generation form never reopens, and a change of signed-in user, or withdrawing surveys, forgets which surveys were opened. The SDK keeps no timer of its own for a reopened survey.

### Documentation

- **Journey surveys.** The README's "Preference Collector surveys" gains "Journey surveys": how a survey screen of a Journey is recognised (`formExperience` and `isJourneyAd()`), why surveys must be declared, when the Journey moves past the survey, and what completes it, with a compiled example. The same section is in the iOS and Android READMEs. "Journey Lead Forms" names both descriptors and links to it.
- The survey section starts the SDK on API version 2025-11-01 in code, has a standalone survey card example, says the `LeadForm*` types drive surveys too, and corrects two recovery rules: `renderer_gone` before the survey opened is retryable, and a survey that was opened reopens from the same loaded ad with its saved answers for 60 minutes from the first open (Step 7 keeps "never reopen" for Lead Generation forms).
- `disableInteractiveExperiences()` is documented as closing Lead Generation forms only, and the Journey examples read the completion key from `tracking.completions` instead of hard-coding it.

## 0.10.0 - 2026-12-07

### Added

- The SDK adds optional timing values of its own to Admoai tracking events; you do not need to do anything.

## 0.9.0 - 2026-12-07

### Added

- **Lead Generation forms.** A Lead Generation ad is a native creative your app renders. On tap, its form opens in a secure web view owned by the SDK. Read the README section "Lead Generation forms" (needs `apiVersion: "2025-11-01"`).
  - **Opt-in, keys only.**
    - `AdMoai.enableInteractiveExperiences(LeadFormValueProvider)`, `disableInteractiveExperiences()` and the read-back `interactiveExperiencesEnabled`.
    - The provider lists the Standard keys the app can fill (`StandardAttributeKey`: firstName, lastName, fullName, email, phone, age, gender). Requests carry those key names only, never values. There are no Custom keys.
    - Support is declared only on a device that can host the form: an Android WebView with web message listeners, or iOS 14.
  - **Decode.**
    - `Creative.interactiveExperience` is a `LeadGenerationExperience` (formId, formInstanceId, preparedVersionId, prefillAttributeKeys, expiresAt), an `UnsupportedInteractiveExperience` (unknown or malformed, including an off-contract `formInstanceId`) or `null`.
    - The launch URL and the preparation token are never public, never logged.
  - **Controller.** `AdMoai.createLeadFormController(creative, presentation:, host:)` returns a `LeadFormController`, or `null`; it never throws.
    - Methods: `prepare()` (optional prewarm), `open()`, `setVisible(bool)`, `retry()`, `handleBack()` (Android system Back), `dispose()`.
    - `state` is a `ValueListenable<LeadFormState>`: Idle, Preparing, Prepared, Activating, ReadyToShow, Visible, Submitting, Submitted(leadId, submittedAt), Failed(errorCode, retryable), Expired, Disposed.
  - **Presentation and host.** `LeadFormView(controller:)` attaches the native view the controller owns, so a rebuild never reloads it. `LeadFormPresentation` is `inline` or `fullScreen`. `LeadFormHost` receives `onRequestClose` and `onOpenExternalLink` (`LeadFormLinkPurpose.privacyPolicy`, `.websiteCta`).
  - **Prefill.** `lookUpValues` is called only after the viewer opened a form and it activated, only for the keys that form asks for, within 1.5 s. Blank, over-long and off-catalog values are dropped. Values are never logged or kept.
  - **Form events.** The SDK fires form open, form start and website click from the URLs the activation authorized: once per form instance, with three attempts (at once, then after 1 s and 2 s). The website click is fired only when its link was handed to the app. The SDK never fires the creative's click or impression.
  - **Lifecycle.**
    - Handshake deadlines count foreground time only. A ready form the app does not show within 30 s fails retryably, and `retry()` shows it again; that clock runs only while the app is in the foreground, the form's view is mounted in the route on top with TickerMode on, and the app's last `setVisible` report is not `false`. A refused answer to the step in flight ends the form with `bridge_error`.
    - Handshake deadlines from the contract pack: a page that does not answer in time fails with `temporary_failure` (retryable), and `retry()` loads it again.
    - A viewer's open survives retries, and `open()` after a retryable failure retries.
    - Expiry is judged by the server's clock (the response's `Date`) on a monotonic clock.
    - At most two forms stay prepared and hidden; a further `prepare()` waits and starts by itself when a place frees.
    - Forms are disposed on a user change, disable, a new provider, `disposeAllLeadForms()` and `AdMoai.dispose()`.
    - A controller dropped without `dispose()` releases its native view.
  - **Secure surface.**
    - No camera, microphone, location, motion, file or JavaScript dialog prompt, and no link menu or link preview; on Android the text selection toolbar has no Share, Web search or text-processing apps.
    - The form's own origin only, main frame only.
    - No popups and no file or content access.
    - A navigation away ends the form with `navigation_blocked`, on Android and iOS alike.
  - **Failure codes, the same as the iOS and Android SDKs:** `temporary_failure`, `rate_limited`, `renderer_gone` (retryable until the form activated), `form_not_available`, `navigation_blocked`, `reloaded`, `bridge_error`, `surface_unavailable`, `unauthorized`, `revoked`. An expired preparation is the `LeadFormExpired` state.
  - **Platform.** New Android dependency: `androidx.webkit:webkit:1.12.1`. The iOS pod and the Swift package now declare iOS 14.
- E2E runner: adopts `@admoai/sdk-scenarios` 4.2.0, with the Lead Generation scenarios IE1–IE7.
- Platform suite: the secure form surface scenarios run on a real Android WebView in CI (`interactive-instrumented.yml`). Their fixture hook exists only in the plugin's debug build.

### Changed

- **Breaking: the iOS minimum is now 14.0** (was 12.0): the pod and the Swift package declare it, because the form needs iOS 14. Set `platform :ios, '14.0'` in your Podfile and the Runner target's deployment target to 14.0 or later. Android's minimum stays `minSdk 21`.
- `LeadFormView` takes `gestureRecognizers`, so a form inside a scrolling list can scroll.

- `AdMoai.userConfig` is now a getter and a setter (source-compatible). Setting a different user id disposes every Lead Generation form.
- `pubspec.yaml` states the real Flutter floor (`>=3.27.0`) instead of `>=1.17.0`.
- README: the Lead Generation section is a complete implementation guide, in the same outline as the iOS and Android READMEs. Every snippet compiles in CI (`tool/readme_snippets.sh`). Requirements and badges now state Flutter 3.27+ and Dart 3.6+.

## 0.8.0 - 2026-11-18

### Added

- **Typed audience signals.** One setter per Standard key on the request
  builder (`setAgeGroup`, `setGender`, `setAccountType`,
  `setSubscriptionStatus`, `setAccountTenure`, `setActivityFrequency30d`,
  `setLastActivityRecency`), each taking an enum of the catalog's values, and
  `setPublisherSegments` (always an array; duplicates dropped; codes checked
  against `^[a-zA-Z0-9_]+$`). `null` removes a key. `Device` gains `carrier`
  and `category` (`DeviceCategory.phone`, `.tablet`, `.other`). An app that
  sets none of them sends exactly what it sent before. Audience signals need
  Audience Signals enabled on the workspace and `apiVersion` `2025-11-01` to be
  recorded in reporting. (#105)
- **Device carrier and category, opt-in.** `SDKConfig(collectDeviceSignals: true)`
  reads the mobile carrier (Android only, from the default data subscription)
  and the device category (`phone`, `tablet` or `other`) and sends them as
  `device.carrier` / `device.category`. Off by default: a workspace without
  audience signals enabled rejects requests that carry these fields, so an app
  that upgrades and changes nothing sends exactly what it sent before. Values
  set by hand with `setDeviceConfig(carrier:, category:)` are sent either way.
  The package is now a Flutter plugin (Android and iOS native code, no new
  permissions). (#108)
- **Fresh carrier and category on every request (opted-in apps).** `requestAds`
  waits at most 300 ms for a fresh native read and otherwise sends the last
  values read; concurrent requests share one read. A value set by hand is never
  overwritten, `clearDeviceConfig()` stops collection until
  `resetDeviceConfig()`, and a read that lands after either never undoes it.
  `getHttpRequest` stays synchronous and uses the values from build time. (#109)
- **Audience signals guide in the README.** Publisher segments (set, clear,
  reset; 1–32 character codes; at most 20 per request), device carrier and
  category (opt-in collection, a value set by hand, or absent), one request
  example per audience surface, and the validation codes the engine can return.
  (#112) The guide states that the Standard keys and publisher segments also
  need Audience Signals enabled on the workspace (otherwise 422, code 10028).
  (#115)
- **docs: README sections for Carousel and Branded Assets.** Carousel: render
  `creative.slides` in the order given (never re-sorted by `position`), read
  each slide's `contents`, and report with `trackSlideView` / `trackSlideViews`
  / `trackSlideClick` (never `fireClick`). Branded Assets:
  `metadata.assetContext` (`vehicle_marker`), `branded_image`,
  `accessible_label` and `destination_url` through the content lookup, and
  `fireAssetTap`, which is not a click. Sponsored Pin Locations now says
  `pinImage` is a creative-level content key read the same way. (#122)
- **The engine's error code on every 4xx.** `ClientError` and
  `UnexpectedStatusError` gain `errors`: the engine's `{code, message}` entries
  from the response body (empty when it has none), also in the error's
  message. A device `carrier` or `category` sent to a workspace without
  Audience Signals now shows code 10009 on the 400 instead of only "Client
  error: 400". A 422 with errors is still a `ValidationError`, and a malformed
  entry is dropped instead of failing the whole parse. (#124, fixes #113)
- **A warning when audience signals are sent without `apiVersion`.** Like the
  Journey warning: a request that carries a Standard key, publisher segments,
  or a device carrier or category while `SDKConfig.apiVersion` is null logs one
  warning, because the default route matches the values but does not record
  them as audience dimensions. (#124)
- **A debug line when a native read fails.** A failed carrier/category read
  logs one `fine` line on `SDKConfig.logger` (Dart) and a `Log.d` line tagged
  `AdMoai` (Android), with the failure's type only, never a device value.
  `DeviceConfig.systemDefault` takes an optional `logger`. (#124)
- **The iOS plugin is tested.** An XCTest runs the category rule (idiom, iPad
  app on a Mac, Catalyst) and checks that no carrier is ever returned, on an
  iPhone and an iPad simulator in CI. (#124)
- **docs: what each audience value means**, in the README and the dartdoc
  (completed years, a recorded choice, the account's age, one completed
  activity, the 30 x 24 h window, elapsed days, and what `never`, `none`,
  `zero` and `other` mean); carrier and category are not targetable yet; the
  README example shows all seven setters; the refusal table gives the HTTP
  status and the thrown type, with 10028 (422) and 10009 (400). (#124)

### Changed

- **Trip presets renamed to activity.** `trip_frequency_30d` and
  `last_trip_recency` are now `activity_frequency_30d` and
  `last_activity_recency` ("Activity in 30 days" and "Last activity" in the Ad
  Manager), because they count any completed activity: parking sessions,
  rentals, train rides, flights. The Dart names follow:
  `setActivityFrequency30d(ActivityFrequency30d)` and
  `setLastActivityRecency(LastActivityRecency)`, with `times1To2`, `times3To9`
  and `times10Plus` in place of `trips1To2`, `trips3To9` and `trips10Plus`. The
  wire values are unchanged. These setters have not shipped in a release, so
  there is no deprecated alias. (#122)
- The contract tests adopt `@admoai/sdk-scenarios` 2.0.0 (schemaVersion 6): the
  runner sends a scenario's manual `device` and list values in `custom`. (#112)
- The contract tests adopt `@admoai/sdk-scenarios` 3.0.0 (still schemaVersion
  6): the live audience scenarios send `activity_frequency_30d` and
  `last_activity_recency`. (#122)
- The contract tests adopt `@admoai/sdk-scenarios` 3.1.0 (still schemaVersion
  6): AS1, AS20 (device) and AS21 (segments) run with no version header
  (`"apiVersion": "none"`, which the runner already sends as no header), and
  AS6/AS9 pin 2025-11-01. (#124)
- The contract tests adopt `@admoai/sdk-scenarios` 3.2.0 (still schemaVersion
  6): SP16, a Journey screen on a template based on Sponsored Pin Location
  serves the advertiser's matched shops. (#125)

## 0.7.0 - 2026-11-10

### Added

- **Standard formats.** `creative.metadata` exposes `effectiveStandardFormatKey`,
  `effectiveStandardFormatVersion`, `templateSource` and `assetContext`
  (`"vehicle_marker"` on Branded Assets), all `null` when the engine does not
  send them. (#93, #98)
- **Carousel slides.** `creative.slides` lists a Carousel's slides in order,
  each with its id, position, contents and trackers. `trackSlideView` /
  `trackSlideViews` send a slide's `slide_view` once per decision response,
  among the last 500 slide-view URLs the SDK fired (the same bound as pin
  views); `trackSlideClick` sends that view first if it is still pending, then the
  slide's `default` click, and fires the creative's third-party click trackers
  once. A Carousel has no creative-level click: use `trackSlideClick`, not
  `fireClick`. (#95, #99)
- **Custom events.** `fireExpand`, `fireClose` and `fireAssetTap`. (#95)

## 0.6.1 - 2026-10-20

### Fixed

- **A re-rendered pin no longer re-sends its view beacon.** `trackPointViews`
  used to de-duplicate only within one call, so a map re-rendering the same
  response on every zoom or pan sent the same view URLs again. The SDK now
  remembers the last 500 pin-view URLs it fired and sends each one once per
  decision response; a new response returning the same location is still
  reported. `trackPointView` follows the same rule; `trackPointTap` and
  `trackPointClick` are unchanged, and nothing is retried. **Reported
  `pin_view` counts do not change** — the server was already de-duplicating;
  this only removes the wasted requests. Calling `trackPointViews` on every
  render is now the intended integration; an app-side "already viewed" set is
  no longer needed. (#63)

## 0.6.0 - 2026-10-13

### Added

- **Sponsored Pin Locations** — a distance search on the request
  (`setDistanceTargeting` with `Distance.radius` or `Distance.bounds`, never
  both, plus an optional `limit`), typed access to the places that answered it
  (`creative.matchedPoints`, nearest first, tolerant per entry), and point-level
  tracking (`trackPointView` / `trackPointViews` / `trackPointTap` /
  `trackPointClick`). Nothing fires automatically: the SDK draws no map and
  cannot know which pins the user saw. A tap is free; a click is billable and
  *replaces* `fireClick` for that gesture. Requires decision-engine API version
  `2025-11-01`. (#56)

### Fixed

- `fireClick` no longer follows the tracking endpoint's `302`. The redirect is
  meant for browsers that navigate with the tracking URL; a beacon takes the
  first response as final and never requests the advertiser's landing page.
  Opening the destination is the app's job, from the creative's contents. (#59)

### Documentation

- A Sponsored Pin campaign needs a distance search on the request to serve. (#57)

## 0.5.1 - 2026-09-22

### Fixed

- Third-party tracker URLs with embedded credentials (`user:pass@`) or a
  fragment are now discarded at dispatch validation with sanitized, URL-free
  reasons — defense in depth alongside the Ad Manager's creation-time
  rejection, matching the iOS and Android SDKs.

## 0.5.0 - 2026-09-21

### Added

- **Third-party event trackers** — `fireImpression`/`fireClick` automatically fan
  out the fixed agency tracking URLs the engine serves under
  `tracking.thirdPartyTrackers` (`X-Decision-Version: 2025-11-01`), with public
  signatures unchanged. Impression trackers fire on `fireImpression`; *any*-click
  trackers on every valid click; *specific* trackers only when the reported key
  equals their `eventKey`. Exactly one attempt per matching tracker per
  invocation, byte-identical URLs deduplicated per invocation, and more than 10
  valid entries discards the whole collection. Dispatch uses a dedicated
  credential-isolated client (plain GET, no identity headers, redirects
  terminal, per-tracker failure isolation) and tracker URLs are never logged.
  A URL the platform parser cannot round-trip byte-identically (e.g. a raw
  `%%MACRO%%`) is discarded rather than fired mutated. Decoding is tolerant
  per entry; older SDK versions ignore the field.

### Tests

- Test: Live third-party tracker E2E runner
  (`test/e2e/third_party_tracker_e2e_test.dart`, tag `e2e`) — 8 scenarios driving
  the real SDK against a locally-seeded decision-engine and Turso, self-seeding
  its tracker fixtures and asserting the wire byte-identically. Excluded from the
  offline gate.

## 0.4.0 - 2026-08-06

Adds **Journey Takeover Ads** support — additive and backward-compatible. Requires decision-engine API version **`2025-11-01`** or later (set `SDKConfig.apiVersion = "2025-11-01"`); older versions ignore the Journey fields and behave exactly as before.

Also carries the cross-SDK parity pass: the divergences from the Android reference
implementation found by a line-by-line contract review, plus the live end-to-end
verification that proves the SDK and the decision-engine actually agree. Signed off
with three consecutive runs of the 70-scenario live E2E suite against a local
decision-engine — 70 passed, 0 failed, 0 skipped each, with the wizard-parity group
mechanically enforced (`ADMOAI_JOURNEY_E2E_REQUIRE_WIZARD=1`) so the
platform-writes/engine-reads seam could not silently go unverified.

### Features — Journey Takeover Ads

- Feat: Journey request context — top-level `sessionId` and `journeyOpt` (`JourneyOpt.optIn` / `optOut`) on the request; builder `setSessionId` / `clearSessionId` / `setJourneyOpt` / `clearJourneyOpt`; sticky-but-rotatable session via `AdMoai.initialize(sessionId:)` + `AdMoai.setSessionId` / `clearSessionId` (per-request builder override wins). `sessionId` is trimmed and omitted when blank; over-length values (> 256 UTF-8 bytes) are sent as-is with a PII-safe warning (reason token only).
- Feat: Read-only Journey response metadata — `Creative.journey` (`CreativeJourney`: `dealId`, `instanceId`, `definitionKey`, `stageId`, `stageKey`, `stageNodeId`, `sessionId`, `optStatus`, `isCompletion`, `pricingModel`, `fallbackBillingMode`) and `JourneyHelper` extension (`isJourneyAd`, read-only getters, `isJourneyCompletion`, `hasCompletionUrl`).
- Feat: Journey tracking — `Tracking.completions` + `getCompletionUrl` + `TrackingType.completion`, and `AdMoai.fireCompletion(tracking, key:)` for `custom_event` completion deals.
- Feat: No-ad helpers — `Decision.hasCreative` / `isNoAd` treat `creatives: []` (single-brand takeover protection) and `creatives: null` (no-fill) uniformly as no-ad; the SDK never substitutes a local/cached/competing ad.
- Feat: Deprecation-aware logging — a single warning is logged when a response carries `X-API-Deprecated: true` (with sunset date when present).

### Fixes — Journey Takeover Ads

- Fix: Tracking requests now send `X-Tracking-Version` (from `apiVersion`) instead of `X-Decision-Version`. The engine's tracking endpoint version-routes on `X-Tracking-Version` only; the previous header silently routed Journey callbacks to a handler that skipped Journey enrichment and custom-event completion.

### Features — cross-SDK parity

- Feat: `AdMoai.fireCustomEvent(tracking, key)` — matches the Android SDK's name.
  `fireCustom` is kept as a `@Deprecated` alias that forwards to it, so existing
  integrations keep compiling; it will be removed in 1.0.0.

### Fixes — cross-SDK parity

- Fix: `Creative.isJourneyAd()` now requires a real server-issued `dealId` or
  `instanceId` instead of merely a non-null `journey` block. The Tolerant Reader
  decodes `"journey": {}` (or a block whose fields are all missing/retyped) into a
  non-null `CreativeJourney` with every field `null`, so a normal ad could report
  `isJourneyAd() == true` while every accessor returned `null`. Matches the Android
  SDK.
- Fix: `fireCompletion` now warns when `SDKConfig.apiVersion` is `null`. The
  tracking endpoint version-routes on `X-Tracking-Version` (derived from
  `apiVersion`); without it the callback hits the legacy handler and the completion
  is **not recorded**, so CPT revenue was silently lost while the fire looked
  successful.
- Fix: A warning is now logged when a request carries Journey context
  (`sessionId` / `journeyOpt`) but `apiVersion` is `null` — the engine silently
  ignores the Journey fields and serves normal ads, which is otherwise invisible.
- Fix: `fireTracking` now requires an absolute `http`/`https` URL with a non-empty
  host. The previous check accepted any value with a scheme, admitting `mailto:`,
  `file:`, `ftp://` and hostless strings. The rejection warning remains PII-safe
  (reason only, never the URL).
- Fix: `test/integration_live_test.dart` made no network calls at all.
  `TestWidgetsFlutterBinding` installs an `HttpOverrides` that answers every request
  with a mocked HTTP 400, and the suite soft-logged those as warnings — so it passed
  green while covering nothing. It now clears the override.
- Fix: `Creative.isSkippable()` always returned `false` and
  `Creative.getSkipOffset()` always returned `null`. Both matched the content keys
  `isSkippable` / `skipOffset` in camelCase, while the platform creates template
  fields in snake_case and a live serve returns `is_skippable` / `skip_offset` — so
  neither could ever match. The tests that covered them used camelCase fixtures, so
  they encoded the same wrong assumption as the code and passed throughout. Both now
  prefer the engine-owned `metadata.isSkippable` / `metadata.skipOffsetSeconds`
  (the only source the iOS SDK reads) and accept either casing in the content
  fallback. The identical fix is applied to the Android SDK, which had the same
  mismatch.
- Fix: `Metadata` dropped three fields the engine's `2025-11-01` contract sends and
  that both iOS and Android model: `impId`, `skipOffsetSeconds` and `endCardMode`.
  Since the Tolerant Reader discards unknown fields by design, they were silently
  lost — and the engine emits `impId`, the render-level attribution key, on **every**
  journey serve. A Flutter publisher could not read a value their iOS and Android
  counterparts could.

### Tests

- Test: Live Journey E2E runner (`test/e2e/journey_e2e_test.dart`, tag `e2e`,
  driven by `tool/journey_e2e.sh`) — 37 scenarios driving the real SDK against a
  locally-seeded decision-engine, covering request forwarding, stage progression and
  multi-node, opt-in/opt-out, tracking transport and ingestion, frequency capping,
  both completion strategies, mandatory-hold vs optional-skip, geo/location/
  destination targeting, runtime-state TTL expiry and refresh, video delivery, and
  a wizard-parity group driven by a journey authored in the Ad Manager UI. Preflight
  aborts with a diagnosis (exit 2) when the environment is unusable; a missing
  fixture SKIPs rather than FAILs; results are written to
  `build/journey-e2e/report.json`. Excluded from the offline gate
  (`flutter test --exclude-tags "live || e2e"`). For release sign-off,
  `ADMOAI_JOURNEY_E2E_REQUIRE_WIZARD=1` turns a skipped wizard-parity group into a
  failure, so a destroyed hand-built fixture cannot read as green.
- Test: Parity regression guards (`test/journey_parity_test.dart`) for each fix
  above, and a compile-check (`test/doc_examples_compile_test.dart`) that fails the
  build if the README documents an API symbol that does not exist.

- Test: the live E2E runner's ingestion path now sends `X-Tracking-Version` on every
  fired tracking URL, via a single `fireTracking` helper in the harness. `GET
  /v1/tracking` version-routes on that header: without it the callback lands on the
  `v20250101` handler, which has no Journey enrichment, so the row reaches Tinybird
  with an empty `jy` block and is invisible to every Journey KPI — while still
  answering 202, so the scenario passed anyway. §D6 previously fired with a bare
  client and no headers, verifying strictly less than it claimed
  (see admoai-android#80, the same defect on the Android runner; iOS was unaffected).
  Redirects are controlled per-request so a click's 302 is success and is not chased
  to the advertiser URL.
- Test: §Y metric-emission group (Y1/Y2/Y3), ported from the Android runner. These
  procedurally FIRE tracking rather than only asserting a URL was exposed: Y1 fires an
  impression and a click so CTR has data at all; Y2 emits one journey clicked three
  times and another never clicked, which is the acceptance case for adhub#2580
  (impression CTR and Journey CTR must diverge); Y3 spans 3s of real wall-clock before
  completing, so Avg Duration and the Avg Attention Time derived from it are non-zero
  rather than floored at ~0. Verified end to end against a local tinybird-local: all
  rows landed with Journey context, and the deal Y2 targets reported CTR 66.67% against
  Journey CTR 16.67% — the first time that divergence has been demonstrated from the
  Flutter SDK.

### Docs

- Docs: Rewrote the README's Journey Takeover Ads guide — the SDK's ownership split
  as a table, the one-session-every-call rule with both failure modes, the full
  `sessionId` contract (ownership, stickiness, per-request override, when to rotate,
  the 256-byte cap, and that it is PII and not a user id), the three `journeyOpt`
  states with the **omitted-vs-`optOut` permissive trap** called out, that opt-out
  *ends* rather than pauses a journey, all thirteen metadata accessors with a warning
  not to branch UI on stage keys, both completion modes, no-ad as correct takeover
  behaviour, two worked examples, the VAST double-count rule, a common-mistakes
  table, and two self-checks.
- Docs: Corrected "The SDK fires tracking beacons via HTTP requests automatically"
  — it never fires anything automatically. Added the missing `fireCompletion` /
  `fireTracking` / `fireCustomEvent` to the tracking reference, completed the
  response-structure tree (`journey`, `verificationScriptResources`, the five
  tracking lists), and completed the `SDKConfig` table.

### Compatibility

- All changes are additive; existing non-Journey integrations continue to work unchanged.
- The **entire decision response is now parsed as a Tolerant Reader** (docs.admoai.com): unknown fields are ignored, retyped/missing fields degrade to safe defaults (`null`, or `''`/empty for currently non-null fields — a non-breaking choice over widening the public API), and malformed list entries (contents, tracking, verifications, creatives) are dropped instead of throwing. One bad field can no longer drop the whole response, so the SDK survives additive engine evolution without a version bump. Applies to the response envelope, `Creative` shell, `Metadata`, `Content`, `Advertiser`, `Template`, `VastData`, tracking, and Journey blocks.

## 0.3.0

Brings the Flutter SDK to feature parity with iOS v1.4.0 and Android v1.2.0+ and fixes a set of production crash bugs around partial server responses.

### Features

- Feat: `SDKConfig.defaultLanguage` — sets `Accept-Language` header on decision and tracking requests
- Feat: Granular network timeouts — `SDKConfig.requestTimeout`, `connectTimeout`, `receiveTimeout` (Duration, default 10 s each); `AdMoai.initialize` now accepts an optional `http.Client` for cert pinning, proxies, etc.
- Feat: `User-Agent: AdMoaiSDK/{version}` header on decision + tracking requests
- Feat: `Format.video` placement format (requires `apiVersion = "2025-11-01"+`)
- Feat: Destination targeting — `Destination(latitude, longitude, minConfidence)`, builder methods `addDestinationTargeting` / `setDestinationTargeting` / `clearDestinationTargeting`, dedup, `[0.0, 1.0]` validation
- Feat: Video metadata fields on `Metadata` — `duration`, `aspectRatio`, `isSkippable`, `format`, `style`
- Feat: `Advertiser.id` field
- Feat: Open Measurement verification — `VerificationScriptResource` model, `Creative.verificationScriptResources`, `getVerificationResources()` and `hasOMVerification()` helpers, README OM section

### Fixes

- Fix: `Advertiser.name/legalName/logoUrl`, `Template.style`, `Tracking.impressions` relaxed to nullable; partial responses no longer crash on parse
- Fix: `Metadata.advertiserId` and `Metadata.language` relaxed to nullable
- Fix: `getContent`, `getImpressionUrl`, `getClickUrl`, `getCustomUrl`, `getVideoEventUrl` now return `null` instead of throwing `StateError` when the requested key is not present
- Fix: Unmapped HTTP status codes now surface as `UnexpectedStatusError(int statusCode)` instead of being collapsed into a generic `NetworkError`
- Fix: `AdMoaiClient` no longer rewraps typed `APIError`s into `NetworkError` — `ClientError`, `ServerError`, `ValidationError`, `UnexpectedStatusError` now propagate to callers as declared
- Fix: `ServerError` now covers the full 5xx range (was only `500` exactly)

## 0.2.1

- Fix: Tracking requests (`fireImpression`, `fireClick`, `fireCustom`, `fireVideoEvent`) now send the `X-Decision-Version` header when `apiVersion` is configured, matching the decision request

## 0.2.0

- Feat: Video ads support across JSON, VAST Tag, and VAST XML delivery methods
- Feat: Helper methods to detect video ads, extract video URLs, and track video events
- Feat: Skippable ads handling
- Feat: Example app screen for testing video ads

## 0.1.1

- Fix: Special characters like £ now display correctly in ad content by properly implementing UTF-8 encoding for API responses

## 0.1.0

- Initial release
