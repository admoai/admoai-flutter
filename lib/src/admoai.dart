import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' as http_io;

import 'configs.dart';
import 'api_client.dart';
import 'decision_timing.dart';
import 'models/audience_signals.dart';
import 'models/decision_request.dart';
import 'models/decision_response.dart';
import 'models/decision_request_builder.dart';
import 'interactive/lead_form_presentation.dart';
import 'interactive/lead_form_beacon.dart';
import 'interactive/form_controller.dart';
import 'interactive/lead_form_controller.dart';
import 'interactive/lead_form_foreground.dart';
import 'interactive/lead_form_host.dart';
import 'interactive/lead_form_registry.dart';
import 'interactive/secure_form_surface.dart';
import 'models/interactive_experience.dart';
import 'models/form_experience.dart';
import 'utils/device_signals.dart';
import 'utils/device_signals_state.dart';
import 'view_beacon_ledger.dart';
import 'third_party_tracker_dispatcher.dart';
import 'slide_change.dart';
import 'version.dart';

class AdMoai {
  final AdMoaiClient _client;
  final SDKConfig config;
  late AppConfig appConfig;
  late DeviceConfig deviceConfig;
  late UserConfig _userConfig;

  /// The current user. Setting it to a different user id disposes every Lead
  /// Generation form, so one person's details never appear in another person's
  /// form; setting the same id again keeps them. Apps that do not use
  /// [UserConfig] call [disposeAllLeadForms] on sign-out or account switch.
  UserConfig get userConfig => _userConfig;

  set userConfig(UserConfig value) {
    final previous = _userConfig;
    _userConfig = value;
    if (value.id != previous.id) disposeAllLeadForms();
  }

  final http.Client _httpClient;

  /// Fires `tracking.thirdPartyTrackers` through its own credential-isolated
  /// client — never through [_httpClient], whose requests carry the SDK
  /// User-Agent and Admoai headers.
  final ThirdPartyTrackerDispatcher _thirdPartyDispatcher;

  /// Sticky, publisher-owned Journey session identifier inherited by every
  /// request builder created via [createRequestBuilder]. Never auto-generated
  /// or auto-rotated by the SDK; the publisher rotates it explicitly via
  /// [setSessionId] (e.g. a new trip). A per-request [DecisionRequestBuilder.setSessionId]
  /// overrides it. Safe for one active Journey per instance; apps running
  /// overlapping journeys should set `sessionId` per request instead.
  String? _sessionId;

  /// Sponsored Pin view URLs already fired — see [trackPointView].
  final ViewBeaconLedger _pinViews = ViewBeaconLedger();

  /// Carousel slide view URLs already fired — see [trackSlideView]. Its own
  /// instance so slide capacity never competes with pins'.
  final ViewBeaconLedger _slideViews = ViewBeaconLedger();

  /// The recent answers' first-party URLs, so a URL fired through
  /// [fireTracking] can carry its answer's timing pair (bounded, expiring, in
  /// memory only).
  final DecisionTimingRegistry _decisionTimings = DecisionTimingRegistry();

  /// The native signals read in flight, shared by every request that arrives
  /// while it runs, so concurrent or timed-out requests never start more reads.
  Future<void>? _signalsRead;

  /// Upper bound for one native read. A request waits at most
  /// [_requestSignalsBudget] for it; the read itself may finish later and
  /// still refresh the snapshot for the next request.
  static const _nativeReadCap = Duration(seconds: 5);
  static const _requestSignalsBudget = Duration(milliseconds: 300);

  factory AdMoai._({
    required SDKConfig config,
    required AppConfig appConfig,
    required DeviceConfig deviceConfig,
    required UserConfig userConfig,
    http.Client? httpClient,
  }) {
    final resolvedClient = httpClient ?? _defaultHttpClient(config);
    return AdMoai._init(
      config: config,
      appConfig: appConfig,
      deviceConfig: deviceConfig,
      userConfig: userConfig,
      httpClient: resolvedClient,
      // A test-injected client also serves third-party dispatch so stubs can
      // observe the fan-out; in production the dispatcher builds its own
      // dedicated client (nothing shared with the API client).
      thirdPartyClient: httpClient,
    );
  }

  AdMoai._init({
    required this.config,
    required this.appConfig,
    required this.deviceConfig,
    required UserConfig userConfig,
    required http.Client httpClient,
    http.Client? thirdPartyClient,
  })  : _userConfig = userConfig,
        _httpClient = httpClient,
        _thirdPartyDispatcher = ThirdPartyTrackerDispatcher(
          logger: config.logger,
          httpClient: thirdPartyClient,
        ),
        _client = AdMoaiClient(
          baseUrl: config.baseUrl,
          apiVersion: config.apiVersion,
          defaultLanguage: config.defaultLanguage,
          requestTimeout: config.requestTimeout,
          logger: config.logger,
          httpClient: httpClient,
        );

  static http.Client _defaultHttpClient(SDKConfig config) {
    final ioHttpClient = io.HttpClient()
      ..connectionTimeout = config.connectTimeout
      ..idleTimeout = config.receiveTimeout;
    return http_io.IOClient(ioHttpClient);
  }

  static Future<AdMoai> initialize({
    required SDKConfig config,
    UserConfig? userConfig,
    http.Client? httpClient,
    String? sessionId,
  }) async {
    final sdk = AdMoai._(
      config: config,
      appConfig: await AppConfig.systemDefault(),
      deviceConfig: await DeviceConfig.systemDefault(
        collectSignals: config.collectDeviceSignals,
        logger: config.logger,
      ),
      userConfig: userConfig ?? UserConfig.clear(),
      httpClient: httpClient,
    );
    if (sessionId != null) sdk.setSessionId(sessionId);
    return sdk;
  }

  @visibleForTesting
  static AdMoai forTesting({
    required SDKConfig config,
    AppConfig? appConfig,
    DeviceConfig? deviceConfig,
    UserConfig? userConfig,
    http.Client? httpClient,
  }) {
    return AdMoai._(
      config: config,
      appConfig: appConfig ?? AppConfig.clear(),
      deviceConfig: deviceConfig ?? DeviceConfig.clear(),
      userConfig: userConfig ?? UserConfig.clear(),
      httpClient: httpClient,
    );
  }

  // App Configuration
  void setAppConfig({
    String? name,
    String? version,
    String? buildNumber,
    String? identifier,
    String? language,
  }) {
    appConfig = AppConfig(
      name: name ?? appConfig.name,
      version: version ?? appConfig.version,
      buildNumber: buildNumber ?? appConfig.buildNumber,
      identifier: identifier ?? appConfig.identifier,
      language: language ?? appConfig.language,
    );
  }

  void clearAppConfig() {
    appConfig = AppConfig.clear();
  }

  Future<void> resetAppConfig() async {
    appConfig = await AppConfig.systemDefault();
  }

  // Device Configuration

  /// Sets device values by hand. Only the arguments you pass change.
  ///
  /// A manual `carrier` or `category` wins over the automatic value and is
  /// sent whether or not [SDKConfig.collectDeviceSignals] is on. On a
  /// workspace without Audience Signals the engine refuses a request that
  /// carries either one: `requestAds` throws a [ClientError] with
  /// `status == HTTPStatus.badRequest` and code 10009 in `errors`.
  void setDeviceConfig({
    String? id,
    String? model,
    String? manufacturer,
    String? os,
    String? osVersion,
    String? timezone,
    String? language,
    String? carrier,
    DeviceCategory? category,
  }) {
    deviceConfig = applyManualDeviceConfig(
      deviceConfig,
      id: id,
      model: model,
      manufacturer: manufacturer,
      os: os,
      osVersion: osVersion,
      timezone: timezone,
      language: language,
      carrier: carrier,
      category: category,
    );
  }

  /// Clears every device value, carrier and category included.
  ///
  /// Requests built after this call carry no carrier or category until
  /// [resetDeviceConfig] runs, unless you set them again with
  /// [setDeviceConfig]. A request built before the clear keeps its values.
  void clearDeviceConfig() {
    deviceConfig = DeviceConfig.clear();
  }

  /// Reads the device values again and discards manual ones.
  ///
  /// Carrier and category are read again only when
  /// [SDKConfig.collectDeviceSignals] is on; otherwise they stay absent.
  Future<void> resetDeviceConfig() async {
    deviceConfig = await DeviceConfig.systemDefault(
      collectSignals: config.collectDeviceSignals,
      logger: config.logger,
    );
  }

  // User Configuration
  void setUserConfig({
    String? id,
    String? ip,
    String? timezone,
    Consent? consent,
  }) {
    userConfig = UserConfig(
      id: id ?? userConfig.id,
      ip: ip ?? userConfig.ip,
      timezone: timezone ?? userConfig.timezone,
      consent: consent ?? userConfig.consent,
    );
  }

  void clearUserConfig() {
    userConfig = UserConfig.clear();
  }

  // Journey session
  /// Sets the sticky, publisher-owned Journey [sessionId] inherited by future
  /// request builders. Rotate it when the publisher's own rules decide a new
  /// journey begins (e.g. device locked 2h+). Emits a PII-safe warning (reason
  /// token only, never the value) when the engine would treat it as absent.
  void setSessionId(String sessionId) {
    final reason = journeySessionIdRejectionReason(sessionId);
    if (reason != null) {
      config.logger.warning(
        'sessionId will disable Journey (reason: $reason)',
      );
    }
    // Normalize so the stored value matches what is serialized: trim, and
    // treat blank-after-trim as "no session" (null). Over-length values are
    // kept as-is (the engine is authoritative and rejects them server-side).
    final trimmed = sessionId.trim();
    _sessionId = trimmed.isEmpty ? null : trimmed;
  }

  void clearSessionId() {
    _sessionId = null;
  }

  // SDK Operations
  DecisionRequestBuilder createRequestBuilder() {
    return DecisionRequestBuilder(
      appConfig: appConfig,
      deviceConfig: deviceConfig,
      userConfig: userConfig,
      sessionId: _sessionId,
      logger: config.logger,
    );
  }

  Future<APIResponse<DecisionResponse>> requestAds(
      DecisionRequest request) async {
    _warnIfJourneyWithoutApiVersion(request);
    var toSend = request;
    if (autoStateOf(deviceConfig).auto) {
      // Waits at most 300 ms for the shared native read; on failure or timeout
      // the last snapshot is used. Then the request carries the SDK's current
      // carrier and category: refreshed, manual, or absent after a clear.
      try {
        await _readSignalsShared().timeout(_requestSignalsBudget);
      } on TimeoutException {
        // The read keeps running and refreshes the snapshot when it lands.
      }
      final device = request.device;
      if (device != null) {
        final current = deviceConfig;
        toSend = _withDevice(
          request,
          Device(
            id: device.id,
            model: device.model,
            manufacturer: device.manufacturer,
            os: device.os,
            osVersion: device.osVersion,
            timezone: device.timezone,
            language: device.language,
            carrier: current.carrier,
            category: current.category,
          ),
        );
      }
    }
    _warnIfAudienceWithoutApiVersion(toSend);
    _warnIfInteractiveExperienceWithoutApiVersion();
    await _awaitSurfaceCheck();
    final response = await _client.requestDecision(toSend,
        interactiveExperience: _interactiveExperienceCapability());
    _stampLeadGenerationDeadlines(response);
    // Only an answer that was measured (a success that decoded) is remembered.
    final timing = decisionTimingOf(response);
    if (timing != null) {
      _decisionTimings.remember(
          firstPartyTrackingUrls(response.body.data ?? const <Decision>[]),
          timing);
    }
    return response;
  }

  /// Gives every Lead Generation form in [response] a deadline that the device's
  /// wall clock cannot move: its time left by the server's `Date`, counted on a
  /// monotonic clock from now. Without a usable `Date` the form keeps its
  /// `expiresAt`, judged against the device clock.
  static void _stampLeadGenerationDeadlines(
      APIResponse<DecisionResponse> response) {
    final receivedAt = leadGenerationMonotonicNow();
    final deviceNow = DateTime.now();
    final DateTime serverDate;
    try {
      final raw = response.response.headers['date'];
      if (raw == null) return;
      serverDate = io.HttpDate.parse(raw);
    } catch (_) {
      return;
    }
    for (final decision in response.body.data ?? const <Decision>[]) {
      for (final creative in decision.creatives ?? const <Creative>[]) {
        final experience = creative.interactiveExperience;
        if (experience is LeadGenerationExperience) {
          stampLeadGenerationDeadline(experience,
              serverDate: serverDate,
              deviceNow: deviceNow,
              receivedAt: receivedAt);
        }
        final form = creative.formExperience;
        if (form != null) {
          stampFormDeadline(form, form.expiresAt,
              serverDate: serverDate,
              deviceNow: deviceNow,
              receivedAt: receivedAt);
        }
      }
    }
  }

  /// Joins the native read in flight, or starts one. The result is written
  /// back only if [deviceConfig] is still the config captured when the read
  /// started: a clear, set, reset or reassignment made meanwhile wins, and an
  /// older read can never overwrite a newer config.
  Future<void> _readSignalsShared() {
    final pending = _signalsRead;
    if (pending != null) return pending;
    final captured = deviceConfig;
    final read =
        collectDeviceSignals(timeout: _nativeReadCap, logger: config.logger)
            .then((signals) {
      if (signals != null && identical(deviceConfig, captured)) {
        deviceConfig = applyAutoSignals(captured, signals);
      }
    }).whenComplete(() => _signalsRead = null);
    _signalsRead = read;
    return read;
  }

  static DecisionRequest _withDevice(DecisionRequest r, Device device) =>
      DecisionRequest(
        placements: r.placements,
        targeting: r.targeting,
        user: r.user,
        device: device,
        app: r.app,
        sessionId: r.sessionId,
        journeyOpt: r.journeyOpt,
      );

  /// Synchronous: never refreshes native signals; sends the builder's snapshot.
  HTTPRequest getHttpRequest(DecisionRequest request) {
    _warnIfJourneyWithoutApiVersion(request);
    _warnIfAudienceWithoutApiVersion(request);
    _warnIfInteractiveExperienceWithoutApiVersion();
    return _client.getDecisionRequest(request,
        interactiveExperience: _interactiveExperienceCapability());
  }

  /// The decision endpoint version-routes on `X-Decision-Version`; Journey fields
  /// only reach the Journey-capable handler on `2025-11-01` or later. Without an
  /// [SDKConfig.apiVersion] the engine **silently** ignores `sessionId` /
  /// `journeyOpt` and serves normal ads — no error, no empty response, nothing to
  /// notice. Warn so the misconfiguration is visible during integration rather
  /// than read as "no Journey was eligible".
  void _warnIfJourneyWithoutApiVersion(DecisionRequest request) {
    if (config.apiVersion != null) return;
    // Mirror the wire: a blank-after-trim sessionId is never sent, so it is not
    // Journey context and must not trigger the warning.
    final hasSession = (request.sessionId?.trim().isNotEmpty ?? false);
    if (!hasSession && request.journeyOpt == null) return;
    config.logger.warning(
      'Journey context set but apiVersion is null; Journey will be ignored.',
    );
  }

  static const Set<String> _audienceKeys = {
    AudienceSignalKey.ageGroup,
    AudienceSignalKey.gender,
    AudienceSignalKey.accountType,
    AudienceSignalKey.subscriptionStatus,
    AudienceSignalKey.accountTenure,
    AudienceSignalKey.activityFrequency30d,
    AudienceSignalKey.lastActivityRecency,
    AudienceSignalKey.publisherSegments,
  };

  /// Audience signals (the Standard keys, publisher segments, device carrier
  /// or category) sent without [SDKConfig.apiVersion] go to the default route:
  /// they are validated and matched, but **not** recorded as audience
  /// dimensions in reporting, and nothing in the response says so. Warn, the
  /// same way as for Journey, so the misconfiguration shows during integration.
  /// Checks the request as sent (after the per-request device refresh).
  void _warnIfAudienceWithoutApiVersion(DecisionRequest request) {
    if (config.apiVersion != null) return;
    final hasKey =
        request.targeting?.custom?.any((c) => _audienceKeys.contains(c.key)) ??
            false;
    final device = request.device;
    final hasDevice =
        device != null && (device.carrier != null || device.category != null);
    if (!hasKey && !hasDevice) return;
    config.logger.warning(
      'Audience signals set but apiVersion is null; they are matched but not '
      'recorded as audience dimensions in reporting. Set apiVersion '
      '"2025-11-01".',
    );
  }

  LeadFormValueProvider? _leadFormValueProvider;

  /// Declares that the app hosts the Lead Generation form.
  /// Replaces a previous provider. A new SDK version alone never advertises
  /// support.
  void enableInteractiveExperiences(LeadFormValueProvider provider) {
    final previous = _leadFormValueProvider;
    _leadFormValueProvider = provider;
    // Forms opened with another provider must not outlive it.
    if (previous != null && !identical(previous, provider)) {
      _disposeForms(FormExperienceType.leadGeneration);
    }
    // Warm the device check, so the first request already knows the answer.
    unawaited(_awaitSurfaceCheck());
    // Lead Generation deadlines count foreground time only.
    watchLeadFormForeground();
  }

  /// Whether the app opted in with [enableInteractiveExperiences] and has not
  /// withdrawn it, and this device is not known to be unable to host the
  /// secure form view (as on iOS and Android; the device check answers once,
  /// shortly after the opt-in).
  bool get interactiveExperiencesEnabled =>
      _leadFormValueProvider != null && !_knownUnableToHost;

  /// The next request carries no `interactiveExperience` (or, with surveys
  /// declared, lists surveys alone).
  ///
  /// Every Lead Generation form is disposed; surveys are not.
  void disableInteractiveExperiences() {
    _leadFormValueProvider = null;
    _disposeForms(FormExperienceType.leadGeneration);
  }

  bool _preferenceCollectorEnabled = false;

  /// The survey API-version warning is said once per instance.
  bool _surveyApiVersionWarned = false;

  /// Declares that the app shows Preference Collector surveys. Until it is
  /// called, requests say the app opens lead forms only (or nothing, without
  /// [enableInteractiveExperiences]) and the engine never sends a survey. It
  /// needs no value provider and leaves [enableInteractiveExperiences] as it
  /// is: an app may declare surveys, lead forms, or both. Surveys are served
  /// only on API version 2025-11-01.
  void enablePreferenceCollector() {
    _preferenceCollectorEnabled = true;
    // Warm the device check, so the first request already knows the answer.
    unawaited(_awaitSurfaceCheck());
    // Form deadlines count foreground time only.
    watchLeadFormForeground();
  }

  /// Withdraws [enablePreferenceCollector]: the next request no longer lists
  /// surveys, and every survey this instance handed out is disposed. Lead forms
  /// are unaffected.
  void disablePreferenceCollector() {
    _preferenceCollectorEnabled = false;
    _disposeForms(FormExperienceType.preferenceCollector);
    // A survey kept from before is never reopened past its serve deadline.
    _leadForms.forgetOpenedSurveys();
  }

  /// Whether the app declared surveys with [enablePreferenceCollector], has not
  /// withdrawn it, and this device is not known to be unable to host the
  /// secure form view.
  bool get preferenceCollectorEnabled =>
      _preferenceCollectorEnabled && !_knownUnableToHost;

  bool _saveToWalletEnabled = false;

  /// The Save to Wallet API-version warning is said once per instance.
  bool _walletApiVersionWarned = false;

  /// Declares that the app shows Save to Wallet ads. Until it is called, the
  /// engine never sends one. The ad is an ordinary creative: on a tap, open its
  /// `destination_url` exactly as received, in the system browser, and fire the
  /// creative's click. It needs no wallet code, no permission and no value
  /// provider, and leaves [enableInteractiveExperiences] and
  /// [enablePreferenceCollector] as they are. These ads are served only on API
  /// version 2025-11-01.
  void enableSaveToWallet() => _saveToWalletEnabled = true;

  /// Withdraws [enableSaveToWallet]: the next request no longer lists it.
  void disableSaveToWallet() => _saveToWalletEnabled = false;

  /// Whether the app declared Save to Wallet ads with [enableSaveToWallet] and
  /// has not withdrawn it. Any device can show them.
  bool get saveToWalletEnabled => _saveToWalletEnabled;

  final LeadFormRegistry _leadForms = LeadFormRegistry();

  /// Test seam: the native surface each controller drives (null = the real one).
  @visibleForTesting
  LeadFormSurface Function()? leadFormSurfaceFactoryForTesting;

  /// Disposes every Lead Generation form this instance handed
  /// out. Apps that do not use [UserConfig] call it on sign-out and account
  /// switch, so one person's form never outlives them.
  void disposeAllLeadForms() => _leadForms.disposeAll();

  void _disposeForms(FormExperienceType type) =>
      _leadForms.disposeWhere((c) => identical(formControllerType(c), type));

  static bool Function() _secureSurfaceAvailable = _deviceHostsSecureSurface;

  /// The real check: the answer the plugin gave (once per process) on whether
  /// this device can host the secure form view. `false` until that answer
  /// arrived, so a request never advertises support the device may lack.
  static bool _deviceHostsSecureSurface() => LeadFormSurface.isSupportedCached;

  @visibleForTesting
  static set secureSurfaceAvailableForTesting(bool Function()? check) {
    _secureSurfaceAvailable = check ?? _deviceHostsSecureSurface;
  }

  /// Whether this device can host the Lead Generation form: the secure web view
  /// exists. An app on a device that cannot host it never advertises support,
  /// so it is never served an ad it cannot open.
  bool get _canHostInteractiveExperience => _secureSurfaceAvailable();

  /// Whether the device is known to be unable to host the form. While the
  /// plugin's one answer is pending this is false, so reading an opt-in right
  /// after enabling it says what the app declared.
  bool get _knownUnableToHost =>
      identical(_secureSurfaceAvailable, _deviceHostsSecureSurface)
          ? LeadFormSurface.isKnownUnsupported
          : !_secureSurfaceAvailable();

  /// Asks the plugin, once, whether the device can host the form, so the
  /// synchronous capability check has an answer when a request is built.
  Future<void> _awaitSurfaceCheck() async {
    if ((_leadFormValueProvider == null && !_preferenceCollectorEnabled) ||
        !identical(_secureSurfaceAvailable, _deviceHostsSecureSurface)) {
      return;
    }
    await LeadFormSurface.isSupported();
  }

  /// Creates the controller that prepares and opens the Lead
  /// Generation form of [creative], shown as [presentation] and reporting to
  /// [host]. Returns `null` when the app has not opted in (see
  /// [enableInteractiveExperiences]), the device has no secure form view, or the
  /// creative has no usable Lead Generation experience: render that creative as
  /// before, or not at all.
  ///
  /// Call it once per served creative and dispose the controller when its form
  /// goes away.
  LeadFormController? createLeadFormController(
    Creative creative, {
    required LeadFormPresentation presentation,
    required LeadFormHost host,
  }) {
    final provider = _leadFormValueProvider;
    if (provider == null || !_canHostInteractiveExperience) return null;
    final experience = creative.interactiveExperience;
    if (experience is! LeadGenerationExperience) return null;
    try {
      final controller = buildLeadFormController(
        descriptor: experience,
        presentation: presentation,
        host: host,
        log: config.logger.fine,
        warn: config.logger.warning,
        valueProvider: provider,
        fireTracking: _fireFormEvent,
        registry: _leadForms,
        surface: leadFormSurfaceFactoryForTesting?.call(),
      );
      _leadForms.register(controller);
      return controller;
    } catch (e) {
      // Never into the app: a form that cannot be built is not offered.
      config.logger.warning(
        'Lead form controller not created (${e.runtimeType}); '
        'render the creative as an ordinary ad',
      );
      return null;
    }
  }

  /// Creates the controller that prepares and opens the form of [creative]
  /// (its [Creative.formExperience]: a Lead Generation form or a Preference
  /// Collector survey), shown as [presentation] and reporting to [host]. It is
  /// the same [LeadFormController] the lead API returns, with the same states,
  /// methods and callbacks.
  ///
  /// Returns `null`, and logs why, when the creative has no form this SDK can
  /// open, when the app has not declared that kind of form (a lead form needs
  /// [enableInteractiveExperiences], a survey [enablePreferenceCollector]), or
  /// when the device has no secure form view: render that creative as an
  /// ordinary ad, or not at all. A survey asks the app for no values.
  ///
  /// Call it once per served creative and dispose the controller when its form
  /// goes away.
  LeadFormController? createFormController(
    Creative creative, {
    required LeadFormPresentation presentation,
    required LeadFormHost host,
  }) {
    // A Creative the app built itself may carry only the lead descriptor: it
    // opens here as it does through createLeadFormController.
    final lead = creative.interactiveExperience;
    final form = creative.formExperience ??
        (lead is LeadGenerationExperience
            ? formExperienceOfLeadGeneration(lead)
            : null);
    final refusal = formControllerRefusal(
      form: form,
      leadFormsDeclared: _leadFormValueProvider != null,
      surveysDeclared: _preferenceCollectorEnabled,
      canHost: _canHostInteractiveExperience,
    );
    if (refusal != null || form == null) {
      config.logger.fine('No form controller: ${refusal?.reason}');
      return null;
    }
    final isLead = identical(form.type, FormExperienceType.leadGeneration);
    try {
      final controller = buildFormController(
        descriptor: form,
        presentation: presentation,
        host: host,
        log: config.logger.fine,
        warn: config.logger.warning,
        valueProvider: isLead ? _leadFormValueProvider : null,
        fireTracking: _fireFormEvent,
        registry: _leadForms,
        surface: leadFormSurfaceFactoryForTesting?.call(),
      );
      _leadForms.register(controller);
      return controller;
    } catch (e) {
      // Never into the app: a form that cannot be built is not offered.
      config.logger.warning(
        'Form controller not created (${e.runtimeType}); '
        'render the creative as an ordinary ad',
      );
      return null;
    }
  }

  /// The request extension for an app that declared something, or `null` (field
  /// omitted). The forms need a secure form view; Save to Wallet does not. Reads
  /// only the keys. A provider that throws advertises support with no keys; the
  /// exception is not logged because it could carry user data.
  ///
  /// Lead forms alone send today's object, with no `supportedTypes`. Once the
  /// app declared anything else the object lists every type it shows; an app
  /// without lead forms offers no keys.
  InteractiveExperienceCapability? _interactiveExperienceCapability() {
    final provider =
        _canHostInteractiveExperience ? _leadFormValueProvider : null;
    final surveys =
        _preferenceCollectorEnabled && _canHostInteractiveExperience;
    if (provider == null && !surveys && !_saveToWalletEnabled) return null;
    Set<StandardAttributeKey> keys = const <StandardAttributeKey>{};
    if (provider != null) {
      try {
        keys = provider.availableKeys;
      } catch (_) {
        config.logger.fine(
          'availableKeys threw; advertising support with no prefill keys',
        );
      }
    }
    return InteractiveExperienceCapability(
      availableAttributeKeys: keys,
      supportedTypes: surveys || _saveToWalletEnabled
          ? [
              if (provider != null) FormExperienceType.leadGeneration,
              if (surveys) FormExperienceType.preferenceCollector,
              if (_saveToWalletEnabled) FormExperienceType.saveToWallet,
            ]
          : null,
    );
  }

  /// Lead Generation ads, surveys and Save to Wallet ads are served on API
  /// version 2025-11-01 only: with no [SDKConfig.apiVersion], or an older one, the engine ignores
  /// the declaration. Warn during integration, in the iOS and Android SDKs'
  /// words.
  void _warnIfInteractiveExperienceWithoutApiVersion() {
    final version = config.apiVersion;
    if (version != null && version.compareTo(_formsApiVersion) >= 0) return;
    if (_leadFormValueProvider != null) {
      config.logger.warning(
        'Lead Generation ads are served on apiVersion "2025-11-01" only; '
        'this request declares support but will not be served one.',
      );
    }
    if (_preferenceCollectorEnabled && !_surveyApiVersionWarned) {
      _surveyApiVersionWarned = true;
      config.logger.warning(
        'Preference Collector surveys are served on apiVersion "2025-11-01" '
        'only; this request declares surveys but will not be served one.',
      );
    }
    if (_saveToWalletEnabled && !_walletApiVersionWarned) {
      _walletApiVersionWarned = true;
      config.logger.warning(
        'Save to Wallet ads are served on apiVersion "2025-11-01" only; '
        'this request declares support but will not be served one.',
      );
    }
  }

  /// The first API version that serves Lead Generation ads, surveys and Save to
  /// Wallet ads.
  static const String _formsApiVersion = '2025-11-01';

  // Tracking

  /// Whether [url] is an absolute http(s) URL with a host — the only shape a
  /// canonical beacon the engine minted can have. Shared by [fireTracking]'s
  /// guard and the fan-out gate in [fireImpression]/[fireClick], so third-party
  /// trackers can never fire when the canonical beacon was rejected.
  static bool _isAbsoluteHttpUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Fires [url] as given, except when it is exactly one first-party URL of one
  /// recent answer this SDK instance still remembers: then the SDK adds that
  /// answer's timing values to it.
  void fireTracking(String url) =>
      _dispatch(url, _decisionTimings.timingFor(url));

  /// Fires a first-party beacon of an answer whose pair is [timing] (null: fired
  /// as given). The values are appended after the URL is validated; the URL is
  /// never logged, with or without them.
  void _dispatch(String url, DecisionTiming? timing) {
    // Require an absolute http(s) URL with a host. `hasScheme` alone would admit
    // `mailto:`, `file:`, `ftp://…` and scheme-only strings, which cannot be a
    // beacon the engine minted. PII-safe: the URL carries an opaque `?e=` token,
    // so log a redacted reason and never the value.
    if (!_isAbsoluteHttpUrl(url)) {
      config.logger.warning(
        'Tracking URL rejected: not an absolute http(s) URL',
      );
      return;
    }
    final uri = _withTiming(url, timing);
    unawaited(() async {
      try {
        await _sendBeacon(uri);
      } catch (error) {
        // PII-safe: log the error TYPE only, never the object. `http`'s ClientException
        // stringifies as "ClientException: <message>, uri=<uri>", so interpolating `$error`
        // wrote the full tracking URL — including the opaque `?e=` token that encodes the
        // serve-time context — into the publisher's logs. That contradicted the redacted-reason
        // guard a few lines above, and it fired routinely rather than rarely: any connection
        // refusal or TLS failure takes this path.
        config.logger.warning(
          'Tracking request failed (${error.runtimeType}); URL withheld',
        );
      }
    }());
  }

  /// [url] with [timing] appended; a URL the platform cannot parse once the
  /// values are added is fired as given.
  static Uri _withTiming(String url, DecisionTiming? timing) {
    if (timing != null) {
      final appended = Uri.tryParse(timing.appendedTo(url));
      if (appended != null) return appended;
    }
    return Uri.parse(url);
  }

  /// Fires a Lead Generation form event's tracking URL (form open, form start,
  /// website click) with the attempts the iOS and Android SDKs use: at once,
  /// then after one and two seconds, while the engine answers 5xx or the
  /// network fails. Never awaited by the form; never logs the URL.
  void _fireFormEvent(String url) {
    if (!_isAbsoluteHttpUrl(url)) {
      config.logger.warning(
        'Tracking URL rejected: not an absolute http(s) URL',
      );
      return;
    }
    final uri = Uri.parse(url);
    unawaited(deliverFormEventBeacon(
      () => _sendBeacon(uri),
      onGiveUp: () => config.logger.warning(
        'Lead form event not delivered after 3 attempts; URL withheld',
      ),
    ));
  }

  /// One GET of a tracking URL with the SDK's headers. Answers the HTTP status;
  /// throws on a transport error or after [SDKConfig.requestTimeout].
  Future<int> _sendBeacon(Uri uri) async {
    final headers = <String, String>{
      'User-Agent': 'AdMoaiSDK/$sdkVersion',
    };
    // The tracking endpoint (/v1/tracking) version-routes on X-Tracking-Version
    // and ignores X-Decision-Version. Journey enrichment + custom-event
    // completion only run on the versioned tracking handler, so the SDK must
    // send X-Tracking-Version (using the configured apiVersion). When unset,
    // no version header is sent and the engine defaults gracefully.
    if (config.apiVersion != null) {
      headers['X-Tracking-Version'] = config.apiVersion!;
    }
    if (config.defaultLanguage != null) {
      headers['Accept-Language'] = config.defaultLanguage!;
    }
    // A beacon is terminal: the engine records the event on the first
    // response. `/v1/tracking` answers a click with `302 Location:
    // <destination>` so a browser can record and land in one hop, but a
    // beacon is not navigation — the app opens the destination itself.
    // `package:http` follows redirects by default, which sent a second,
    // invisible GET to the advertiser's landing page on every click.
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    return () async {
      final response = await _httpClient.send(request);
      // Drain the body so the connection is released immediately instead
      // of pinning a socket until the idle timeout.
      await response.stream.drain<void>();
      return response.statusCode;
    }()
        .timeout(config.requestTimeout);
  }

  /// Fires the canonical impression beacon and fans out every third-party
  /// impression tracker (`tracking.thirdPartyTrackers`) exactly once, through
  /// the credential-isolated dispatcher. A key with no canonical impression
  /// URL fires nothing — canonical or third-party — so third-party counts can
  /// never exceed ours.
  void fireImpression(Tracking tracking, {String key = 'default'}) {
    final url = tracking.getImpressionUrl(key: key);
    if (url == null) return;
    _dispatch(url, decisionTimingOf(tracking));
    // Fan out only when the canonical beacon actually fired — a rejected
    // canonical URL must not leave third-party counts above ours.
    if (!_isAbsoluteHttpUrl(url)) return;
    _fireThirdPartyTrackers(tracking, const ThirdPartyImpressionEvent());
  }

  /// Fires the canonical click beacon and fans out matching third-party click
  /// trackers: `any`-click trackers on every valid key, `specific` trackers
  /// only when [key] equals their `eventKey`. A key with no canonical click
  /// URL fires nothing at all.
  void fireClick(Tracking tracking, {String key = 'default'}) {
    final url = tracking.getClickUrl(key: key);
    if (url == null) return;
    _dispatch(url, decisionTimingOf(tracking));
    if (!_isAbsoluteHttpUrl(url)) return;
    _fireThirdPartyTrackers(tracking, ThirdPartyClickEvent(key));
  }

  // ---- Sponsored Pin point tracking ----

  /// Reports that one pin became **visible to the user** (`pin_view`). Free.
  ///
  /// **Returning a point is not seeing it. Rendering a point is not seeing it.** The SDK draws
  /// no map and cannot know whether a pin is clustered, behind a sheet or scrolled off screen,
  /// so it never fires this for you — call it from whatever your map tells you about
  /// visibility. Firing on parse would report views of pins nobody saw.
  ///
  /// Pin views are **in addition to** the creative's own impression, never summed into it: one
  /// served creative is one impression however many pins it shows.
  ///
  /// **Once per decision response.** A pin is reported the first time it is shown for the
  /// response that returned it; calling this again for the same point — a re-render, a zoom, a
  /// cluster expanding — sends nothing. A new decision response returning the same location
  /// carries a new view URL and is reported again. The SDK remembers the last 500 view URLs (ten
  /// full responses), and a view is never retried: a beacon that failed to send is not re-sent on
  /// the next render. Taps and clicks are never de-duplicated.
  void trackPointView(MatchedPoint point) {
    for (final item in point.tracking?.views ?? const <TrackingItem>[]) {
      if (_pinViews.claim(item.url)) {
        _dispatch(item.url, decisionTimingOf(point.tracking));
      }
    }
  }

  /// Reports that the user **tapped the marker** (`pin_tap`). Free.
  ///
  /// **A tap is not a click.** The user tapping a marker and a detail card opening is this and
  /// nothing else. Only when they go on to activate the destination does [trackPointClick]
  /// apply — calling that one for a card opening charges the advertiser for someone who only
  /// looked.
  void trackPointTap(MatchedPoint point) =>
      _fireAll(point.tracking?.taps, decisionTimingOf(point.tracking));

  /// Reports that the user **activated the pin's destination** (`click`). Billable at the
  /// campaign's CPC, attributed to this location.
  ///
  /// Fire this **instead of** [fireClick] for the same action, never in addition — both would
  /// count and charge it twice. Navigate to [MatchedPoint.clickUrl] verbatim; the engine has
  /// already resolved which URL this pin should open.
  ///
  /// Third-party trackers do not fan out per point, so this fires the point's beacons only.
  void trackPointClick(MatchedPoint point) =>
      _fireAll(point.tracking?.clicks, decisionTimingOf(point.tracking));

  /// Reports that several pins became visible at once (`pin_view` each) — the bulk form of
  /// [trackPointView], for the usual case of a map drawing a screenful.
  ///
  /// Follows the same once-per-decision-response rule: call it on every render with whatever is
  /// visible, and only pins not yet reported for their response send anything. A point named
  /// twice in one call is reported once.
  ///
  /// There is deliberately no bulk tap or bulk click. Each of those is one user gesture, so a
  /// plural form could only report something that did not happen — and for clicks, bill for it.
  void trackPointViews(List<MatchedPoint> points) =>
      points.forEach(trackPointView);

  // ---- Carousel slide tracking ----

  static const _slideViewKey = 'slide_view';
  static const _slideSwipeKey = 'slide_swipe';
  static const _slideAutoSwipeKey = 'slide_auto_swipe';
  static const _slideClickKey = 'default';

  /// Reports that one slide became **visible to the user** (`slide_view`). Free.
  ///
  /// **Returning a slide is not showing it.** You decide when a slide counts as viewed — the
  /// platform's rule is 50 % of it visible for one continuous second — and call this then.
  /// The SDK draws nothing and never fires on its own.
  ///
  /// **Once per served instance.** A slide is reported the first time it is shown for the
  /// decision response that returned it; scrolling back to it or re-rendering sends nothing.
  /// A new response carries new signed view URLs and is reported again. A view is never
  /// retried.
  ///
  /// Trackers stay attached to their slide: pass the [Slide] you rendered, never the
  /// creative. A slide served without tracking is a no-op.
  ///
  /// Sends **only** the view keyed `slide_view`. A template may file further events in the
  /// slide's `tracking.views`; those are not a view and are never sent from here.
  void trackSlideView(Slide slide) {
    for (final item in slide.tracking?.views ?? const <TrackingItem>[]) {
      if (item.key != _slideViewKey) continue;
      if (_slideViews.claim(item.url)) {
        _dispatch(item.url, decisionTimingOf(slide.tracking));
      }
    }
  }

  /// Reports several slides becoming visible at once — the bulk form of [trackSlideView],
  /// with the same once-per-response rule.
  void trackSlideViews(List<Slide> slides) => slides.forEach(trackSlideView);

  /// Reports that the Carousel **moved to a slide**, and who moved it. Free.
  ///
  /// Call it once each time a different slide settles on screen after the first one, from
  /// the pager's "settled" callback (not on every scroll frame, and not from
  /// `PageView.onPageChanged`, which fires mid-drag):
  ///
  /// - [SlideChange.user]: the user moved it — a drag, a swipe, an arrow or a dot.
  /// - [SlideChange.automatic]: your app moved it on its own — an auto-play timer, never a
  ///   move the user asked for with an arrow or a dot.
  ///
  /// It sends the slide's pending `slide_view` first (exactly what [trackSlideView] sends,
  /// so never call both for the same move), then the slide's `slide_swipe` for a user's
  /// move or `slide_auto_swipe` for an automatic one. Each is sent **once per slide per
  /// decision response**: moving back to a slide, or looping through the Carousel again,
  /// sends nothing more. A new response carries new signed URLs and counts again.
  ///
  /// The first slide shown when the Carousel appears is a view, not a move: report it with
  /// [trackSlideView].
  ///
  /// A swipe is never billed and never fires a third-party tracker. A slide served without
  /// the swipe tracker (an older engine) sends its view only; nothing fails.
  void trackSlideChange(Slide slide, SlideChange change) {
    // The view first, so a swipe never reaches the network before the view of its slide
    // (the same rule a click follows). Dart runs one piece of code at a time and nothing
    // below awaits, so interleaved callers cannot reorder the two.
    trackSlideView(slide);
    final key =
        change == SlideChange.user ? _slideSwipeKey : _slideAutoSwipeKey;
    for (final item in slide.tracking?.views ?? const <TrackingItem>[]) {
      if (item.key != key) continue;
      if (_slideViews.claim(item.url)) {
        _dispatch(item.url, decisionTimingOf(slide.tracking));
      }
    }
  }

  /// Reports that the user **activated a slide** (`click`). Billable.
  ///
  /// A tap on a slide that was not reported as viewed yet sends the slide's `slide_view`
  /// first, then the slide's `default` click. Every click then also fans out the creative's
  /// applicable third-party click trackers once, keyed `default`.
  ///
  /// Only the click keyed `default` is a slide tap. A template may add other clicks to
  /// `tracking.clicks`; they are never sent from here, so a slide with no `default` click
  /// counts its view, sends no click and fans out nothing.
  ///
  /// **Do not route a slide tap through [fireClick]**: a Carousel has no creative-level
  /// click, so that sends nothing.
  void trackSlideClick(Slide slide, Creative creative) {
    // A tap proves the slide was on screen, so its view counts (once) even when the slide
    // carries no click tracker; a click the slide cannot record sends no click and no fan-out.
    trackSlideView(slide);
    final defaults = (slide.tracking?.clicks ?? const <TrackingItem>[])
        .where((c) => c.key == _slideClickKey);
    if (defaults.isEmpty) return;
    final timing = decisionTimingOf(slide.tracking);
    for (final item in defaults) {
      _dispatch(item.url, timing);
    }
    // One fan-out per click, whatever number of `default` beacons the slide carries, and
    // only when one was actually valid (same rule as [fireClick]).
    if (!defaults.any((c) => _isAbsoluteHttpUrl(c.url))) return;
    _fireThirdPartyTrackers(
        creative.tracking, const ThirdPartyClickEvent(_slideClickKey));
  }

  // ---- Standard format custom events ----

  /// Reports that a Tap-to-expand creative actually expanded (custom event `expand`). Not a
  /// click: no click is sent and no third-party click tracker fires.
  void fireExpand(Tracking tracking) => fireCustomEvent(tracking, 'expand');

  /// Reports that an expanded creative was closed (custom event `close`). Not a click.
  void fireClose(Tracking tracking) => fireCustomEvent(tracking, 'close');

  /// Reports that the user tapped a Branded Assets asset (custom event `asset_tap`). Not a
  /// click: use [fireClick] for the creative's destination.
  void fireAssetTap(Tracking tracking) =>
      fireCustomEvent(tracking, 'asset_tap');

  void _fireAll(List<TrackingItem>? items, DecisionTiming? timing) {
    if (items == null) return;
    for (final item in items) {
      _dispatch(item.url, timing);
    }
  }

  void _fireThirdPartyTrackers(
      Tracking tracking, ThirdPartyTrackerEvent event) {
    final trackers = tracking.thirdPartyTrackers;
    if (trackers == null || trackers.isEmpty) return;
    _thirdPartyDispatcher.dispatch(trackers, event);
  }

  /// Fires the custom-event beacon for [key]. Named to match the Android SDK's
  /// `fireCustomEvent`.
  void fireCustomEvent(Tracking tracking, String key) {
    final url = tracking.getCustomUrl(key: key);
    if (url != null) _dispatch(url, decisionTimingOf(tracking));
  }

  /// Deprecated alias for [fireCustomEvent], kept so existing integrations keep
  /// compiling. iOS still exposes `fireCustom`; all three SDKs are converging on
  /// `fireCustomEvent`.
  @Deprecated('Renamed to fireCustomEvent for cross-SDK parity. '
      'Will be removed in 1.0.0.')
  void fireCustom(Tracking tracking, String key) =>
      fireCustomEvent(tracking, key);

  void fireVideoEvent(Tracking tracking, String key) {
    final url = tracking.getVideoEventUrl(key: key);
    if (url != null) _dispatch(url, decisionTimingOf(tracking));
  }

  /// Fires the server-provided Journey completion URL for [key]. Only relevant
  /// for `custom_event` completion deals, where `tracking.completions` is
  /// populated; fire it once when the publisher-mapped completion action
  /// occurs. `final_stage` deals carry no completion URL (completion is
  /// recorded server-side) — do not synthesize one. The SDK never infers or
  /// emits completion locally.
  void fireCompletion(Tracking tracking, {required String key}) {
    final url = tracking.getCompletionUrl(key: key);
    if (url != null) {
      if (config.apiVersion == null) {
        // Billing-critical: /v1/tracking version-routes on X-Tracking-Version,
        // which is derived from apiVersion. With none, the callback lands on the
        // legacy handler, which does not record the completion — so CPT revenue
        // is silently lost while the fire itself looks successful.
        config.logger.warning(
          'Firing Journey completion without apiVersion; it may not record.',
        );
      }
      _dispatch(url, decisionTimingOf(tracking));
    } else if (tracking.completions?.isNotEmpty ?? false) {
      // Completion URLs exist but none matches `key` — a likely publisher
      // mistake. Completion is billing-critical, so surface it rather than
      // silently firing nothing (unlike final_stage, which has no completions).
      config.logger.warning(
        'fireCompletion: no completion URL for key "$key" — nothing fired',
      );
    }
  }

  void dispose() {
    _decisionTimings.clear();
    _leadForms.disposeAll();
    _httpClient.close();
    // Closes the dispatcher's own client; a shared test-injected client is
    // left alone (already closed on the line above).
    _thirdPartyDispatcher.close();
  }
}
