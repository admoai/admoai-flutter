import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../decision_timing.dart';
import '../models/interactive_experience.dart';
import 'bridge_protocol.dart';
import 'lead_form_presentation.dart';
import 'lead_form_foreground.dart';
import 'lead_form_host.dart';
import 'lead_form_prefill.dart';
import '../models/form_experience.dart';
import 'lead_form_registry.dart';
import 'lead_form_state.dart';
import 'secure_form_surface.dart';

/// Prepares and opens one Lead Generation form. Create one per served creative
/// with `AdMoai.createLeadFormController`.
///
/// The app still renders the creative, fires its impression and its single
/// click. The controller never fires a click, never fetches another ad and never
/// shows a stale form.
///
/// Typical use: [prepare] while the creative is on screen, [open] when the
/// viewer taps, show a `LeadFormView` for this controller, call [setVisible]
/// with `true` once it is actually on screen (and with `false` when it is hidden
/// again), and [dispose] when the form goes away, whatever the reason.
///
/// The form is untrusted web content: every message it sends goes through the
/// bridge validator, and neither the preparation token, a message, a prefilled
/// value nor a URL with a query string is ever logged.
///
/// Once the viewer opened the form and it activated, the controller asks the
/// app's [LeadFormValueProvider] for the standard attributes that form requests,
/// within the contract's lookup time, and prefills the form with the answer. It
/// also fires the tracking URLs the activation authorized when the form reports
/// those events.
class LeadFormController {
  LeadFormController._({
    required FormExperience descriptor,
    required this.presentation,
    required LeadFormHost host,
    required LeadFormSurface surface,
    required DateTime Function() clock,
    required Duration? Function() monotonic,
    required ValueListenable<bool> foreground,
    required Duration Function() deadlineClock,
    required String channel,
    required void Function(String) log,
    required void Function(String) warn,
    required LeadFormValueProvider? valueProvider,
    required void Function(String) fireTracking,
    required LeadFormRegistry? registry,
    required BridgeContract contract,
    required Timer Function(Duration, void Function()) timer,
  })  : _valueProvider = valueProvider,
        _fireTracking = fireTracking,
        _registry = registry,
        _contract = contract,
        _timer = timer,
        _descriptor = descriptor,
        _host = host,
        _surface = surface,
        _clock = clock,
        _monotonic = monotonic,
        _foreground = foreground,
        _deadlineClock = deadlineClock,
        _deadlineStamp = formDeadline(descriptor),
        _channel = channel,
        _log = log,
        _warn = warn,
        _launch = formExperienceLaunch(descriptor),
        _id = 'lead_form_${_nextId++}',
        _session = BridgeSession(
            instanceId: descriptor.formInstanceId,
            channel: channel,
            contract: contract,
            receiptKey: _receiptKeyOf(descriptor)) {
    // A survey ends itself at its deadline, so the app hears it before a tap
    // and stops showing the creative (as on iOS and Android). A Lead
    // Generation form keeps checking on open() and retry() only.
    if (_isSurvey) {
      _armExpiry();
      // Timers may not run while the app is in the background: the deadline
      // is real time, so it is checked again on return. The process-wide
      // notifier holds this controller weakly, so a controller the app drops
      // without dispose() can still be collected and its view destroyed.
      final self = WeakReference(this);
      _returnListener = () => self.target?._checkExpiryOnReturn();
      _foreground.addListener(_returnListener!);
    }
  }

  VoidCallback? _returnListener;

  void _stopReturnListener() {
    final listener = _returnListener;
    if (listener == null) return;
    _returnListener = null;
    _foreground.removeListener(listener);
  }

  /// Whether the survey's own deadline still applies: until the page reported
  /// it activated. An activation on the wire is waited for (its own deadline
  /// bounds it); one that failed or was undone leaves the deadline in force.
  bool get _expiryApplies => !_disposed && !_ended && !_activatedReceived;

  /// A survey this SDK instance opened before: the serve deadline (the
  /// descriptor's `expiresAt`) no longer ends it. No timer of its own: the
  /// page reports `expired` when the engine's session has ended.
  bool get _reopensSurvey =>
      _isSurvey && (_registry?.wasSurveyOpened(formInstanceId) ?? false);

  void _checkExpiryOnReturn() {
    if (!_foreground.value ||
        !_expiryApplies ||
        _state.value is LeadFormActivating) {
      return;
    }
    if (_expired()) {
      _expire();
    } else {
      _armExpiry();
    }
  }

  static int _nextId = 0;

  final FormExperience _descriptor;
  final LeadFormHost _host;
  final LeadFormSurface _surface;
  final DateTime Function() _clock;
  final Duration? Function() _monotonic;

  // Measures how long a deadline ran (in the foreground, so no sleep happens
  // then), independent of the expiry clock.
  final Duration Function() _deadlineClock;
  Duration _deadlineResumedAt = Duration.zero;
  final ValueListenable<bool> _foreground;

  /// The server's view of the form's time left, from the response's `Date`;
  /// null when the response gave none (then [_clock] alone judges `expiresAt`).
  final LeadGenerationDeadline? _deadlineStamp;
  final String _channel;
  final void Function(String) _log;
  final void Function(String) _warn;
  final ({Uri launchUrl, String preparationToken}) _launch;
  final String _id;

  /// The native view's id: one per surface generation, so a late message or
  /// event from a page a retry replaced never reaches the new one.
  String get _surfaceId => '${_id}_$_surfaceGeneration';
  BridgeSession _session;

  /// Null for a form that asks the app for no values (a survey).
  final LeadFormValueProvider? _valueProvider;
  final void Function(String) _fireTracking;
  final LeadFormRegistry? _registry;
  final BridgeContract _contract;
  final Timer Function(Duration, void Function()) _timer;

  final ValueNotifier<LeadFormState> _state =
      ValueNotifier<LeadFormState>(const LeadFormIdle());
  final ValueNotifier<bool> _surfaceReady = ValueNotifier<bool>(false);
  // True exactly when handleBack() would hand the press to the form: it follows
  // the state AND the visibility the form has on the wire.
  final ValueNotifier<bool> _backHandled = ValueNotifier<bool>(false);
  StreamSubscription<SurfaceEvent>? _events;

  bool _surfaceStarted = false;
  bool _surfaceDestroyed = false;
  bool _pendingOpen = false;
  int _surfaceGeneration = 0;
  bool _visibleRequested = false;
  // The app's last setVisible report, or null before its first.
  bool? _appReportedVisible;
  bool _visibleOnWire = false;
  bool _activateSent = false;
  bool _activatedReceived = false;
  bool _submittedReceived = false;
  bool _loadFailed = false;
  bool _disposed = false;
  bool _everVisible = false;
  // True once this controller handed the advertiser's website link to the
  // host: only then is the website click reported.
  bool _websiteLinkHanded = false;

  // The page reported the website click before it handed the link: counted when
  // the link reaches the app, as the iOS and Android SDKs do.
  bool _websiteClickPending = false;
  Map<String, Object?>? _activation;

  // The step the page (or the app, for visibility) must complete before its
  // deadline, if any. The clock counts foreground time only.
  Timer? _deadline;
  Set<String> _waitingFor = const <String>{};
  bool _waitingForVisible = false;
  Duration _deadlineLeft = Duration.zero;

  // The form became ready but the app did not show it within the bound; the
  // page is still alive, so retry() shows it again without a reload.
  bool _visibleTimedOut = false;

  // What the activation asked for and authorized. Never holds a value the app
  // answered: the answer goes straight into the prefill message.
  Set<StandardAttributeKey> _requested = const <StandardAttributeKey>{};
  Map<String, String> _authorizedEvents = const <String, String>{};

  // A survey's form_stage_reach URL per step id, from its step_event messages
  // since the last `activated` (which replaces the table).
  Map<String, String> _stepUrls = <String, String>{};

  bool get _isSurvey =>
      identical(_descriptor.type, FormExperienceType.preferenceCollector);
  final Set<String> _fired = <String>{};

  /// When the latest load of the page started, until the page answered
  /// `prepared`; null when that clock could not be read.
  Duration? _formLoadStart;

  /// How long the latest load took, once the page answered `prepared`. Null
  /// until then, and the events then carry the pair without it.
  int? _formLoadMs;
  int _lookupId = 0;
  bool _prefillDone = true;
  Timer? _lookupTimer;

  /// How the app shows the form; told to the form so it draws its own close
  /// button only full screen.
  final LeadFormPresentation presentation;

  /// The form instance this controller drives, as the decision response named
  /// it.
  String get formInstanceId => _descriptor.formInstanceId;

  /// Where the form is now.
  ValueListenable<LeadFormState> get state => _state;

  /// Loads the form hidden and prepares it, so a later [open] is quick. Safe to
  /// repeat: a second call while preparing or prepared does nothing.
  ///
  /// When as many forms as the contract allows are already loaded and hidden,
  /// this one waits, still [LeadFormIdle], and starts loading by itself as soon
  /// as one of them is shown, fails or is disposed; [open] loads it at once.
  Future<void> prepare() => _prepare(force: false);

  Future<void> _prepare({required bool force}) async {
    if (_disposed || _state.value is! LeadFormIdle) return;
    if (_expired()) {
      _expire();
      return;
    }
    if (!force && _registry?.mayPrepare(this) == false) {
      // Queued: it starts by itself when a hidden place frees.
      _registry?.queue(this);
      return;
    }
    // Hold the hidden place before listeners run: one that frees another place
    // must not let a queued form take this one too.
    _surfaceStarted = true;
    _surfaceDestroyed = false;
    _set(const LeadFormPreparing());
    // A listener may have disposed, expired or failed the form meanwhile.
    if (_disposed || _state.value is! LeadFormPreparing) return;
    await _createSurface();
  }

  /// Opens the form: activates it as soon as it is prepared. Safe to repeat.
  ///
  /// The state is up to date when this returns synchronously: read it right
  /// after the call. [LeadFormExpired], [LeadFormDisposed] or a
  /// [LeadFormFailed] that is not retryable means nothing opens, so do not fire
  /// the creative's click. After a retryable failure this retries, and the form
  /// opens once it is prepared.
  Future<void> open() async {
    if (_disposed) return;
    final s = _state.value;
    final retryable = s is LeadFormFailed && s.retryable;
    if ((s is LeadFormIdle ||
            s is LeadFormPreparing ||
            s is LeadFormPrepared ||
            retryable) &&
        _expired()) {
      _expire();
      return;
    }
    switch (s) {
      case LeadFormIdle():
        _pendingOpen = true;
        await _prepare(force: true);
      case LeadFormPreparing():
        _pendingOpen = true;
      case LeadFormPrepared():
        _activate();
      case LeadFormFailed(retryable: true):
        // The viewer's tap: retry, and open once the form is prepared again.
        _pendingOpen = true;
        await retry();
      default:
        break;
    }
  }

  /// Tells the form whether the app is showing it right now. Repeating the same
  /// value does nothing.
  void setVisible(bool visible) {
    if (_disposed) return;
    _appReportedVisible = visible;
    _syncDeadlineClock();
    if (visible == _visibleRequested) return;
    _visibleRequested = visible;
    switch (_state.value) {
      case LeadFormReadyToShow():
        if (visible) _becomeVisible();
      case LeadFormVisible() || LeadFormSubmitting() || LeadFormSubmitted():
        _syncVisibility();
      default:
        break;
    }
  }

  /// Hands the viewer's system Back press to the form while it is visible, and
  /// returns whether it did. The form decides what Back means: it goes back one
  /// stage with every answer kept, or asks to close (answered through
  /// [LeadFormHost.onRequestClose]) where its own Back would close it, and it
  /// ignores the press while submitting. This never reloads the form and never
  /// disposes the controller.
  ///
  /// Returns false and sends nothing before the form is visible, while the app
  /// has it hidden, and after it failed, expired or was disposed: the press then
  /// belongs to the app. [LeadFormView] calls this for Android's system back.
  bool handleBack() {
    if (!_handlesBack) return false;
    return _send('back');
  }

  bool get _handlesBack =>
      !_disposed &&
      _visibleOnWire &&
      (_state.value is LeadFormVisible ||
          _state.value is LeadFormSubmitting ||
          _state.value is LeadFormSubmitted);

  /// Retries after a failure that reported `retryable`. Does nothing in any
  /// other state. A page that failed to load, stopped, or missed a handshake
  /// deadline is loaded again in a fresh view with the same identity; a page
  /// that answered with a retryable error is asked to prepare or activate
  /// again. A viewer's open survives the retry.
  Future<void> retry() async {
    if (_disposed) return;
    final failed = _state.value;
    if (failed is! LeadFormFailed || !failed.retryable) return;
    if (_expired()) {
      _expire();
      return;
    }
    if (_visibleTimedOut && !_surfaceDestroyed) {
      _visibleTimedOut = false;
      _enterReadyToShow();
      return;
    }
    _visibleTimedOut = false;
    if (_loadFailed) {
      await _restartAfterLoadFailure();
    } else if (_activateSent) {
      _activate();
    } else if (_send('retry_prepare')) {
      _set(const LeadFormPreparing());
      _arm(_contract.preparedTimeoutMs, const {'prepared', 'prepare_failed'});
    }
  }

  /// Ends the form: tells it to drop what it holds, destroys the view and
  /// ignores everything after. Safe to repeat. Call it whenever the form goes
  /// away.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _stopReturnListener();
    _endLookup();
    _clearDeadline();
    _requested = const <StandardAttributeKey>{};
    _authorizedEvents = const <String, String>{};
    _stepUrls = <String, String>{};
    _registry?.remove(this);
    String? farewell;
    if (_session.bridgeReadyCount > 0 &&
        _surfaceStarted &&
        !_surfaceDestroyed) {
      try {
        farewell = _session.encode('dispose', const <String, Object?>{});
      } on StateError {
        farewell = null;
      }
    }
    _pendingOpen = false;
    _set(const LeadFormDisposed());
    final events = _events;
    _events = null;
    await events?.cancel();
    if (farewell != null) {
      try {
        await _surface.post(_surfaceId, farewell);
      } catch (_) {
        // Best effort: the page may already be gone.
      }
    }
    await _destroySurface();
  }

  /// Never shows the preparation token or the launch URL.
  @override
  String toString() => 'LeadFormController(formInstanceId: $formInstanceId, '
      'presentation: ${presentation.name}, state: ${_state.value})';

  bool _expired() {
    // A survey this SDK instance already opened is past its serve deadline's
    // reach: reopening it is the engine's call, answered by its page.
    if (_reopensSurvey) return false;
    final stamp = _deadlineStamp;
    if (stamp == null) return !_clock().toUtc().isBefore(_descriptor.expiresAt);
    // Either clock may end it: the monotonic one ignores a device clock set
    // back; the corrected device clock keeps counting while the device sleeps.
    final now = _monotonic();
    final deadline = stamp.monotonic;
    // Both readings from the boot clock, or none: never two time bases.
    return (deadline != null && now != null && now >= deadline) ||
        !_clock()
            .toUtc()
            .add(stamp.serverOffset)
            .isBefore(_descriptor.expiresAt);
  }

  Timer? _expiryTimer;

  /// How long until the preparation's deadline, by the same clocks as
  /// [_expired]: whichever runs out first.
  Duration _untilExpiry() {
    final stamp = _deadlineStamp;
    final offset = stamp?.serverOffset ?? Duration.zero;
    var left = _descriptor.expiresAt.difference(_clock().toUtc().add(offset));
    final now = _monotonic();
    final deadline = stamp?.monotonic;
    if (deadline != null && now != null && deadline - now < left) {
      left = deadline - now;
    }
    return left;
  }

  /// Ends a survey not yet activated when its deadline passes. Re-checks on
  /// firing, since the device clock may have moved meanwhile.
  void _armExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    // A reopened survey has no serve deadline here: nothing to wait for.
    if (_reopensSurvey) return;
    final left = _untilExpiry();
    // Held weakly, like the foreground listener: a pending timer never keeps
    // a survey the app dropped from being collected.
    final self = WeakReference(this);
    _expiryTimer = _timer(
        left < const Duration(seconds: 1) ? const Duration(seconds: 1) : left,
        () => self.target?._onExpiryTimer());
  }

  void _onExpiryTimer() {
    _expiryTimer = null;
    if (!_expiryApplies || _reopensSurvey) return;
    if (_state.value is! LeadFormActivating && _expired()) {
      _expire();
    } else {
      _armExpiry();
    }
  }

  /// The preparation passed its deadline: the page holds a token that can no
  /// longer activate, so it is destroyed and its hidden place freed.
  void _expire() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _stopReturnListener();
    _pendingOpen = false;
    _endLookup();
    _clearDeadline();
    _set(const LeadFormExpired());
    unawaited(_destroySurface());
  }

  /// Starts the deadline of the step that must complete now: the page's
  /// answer, one of [endsOn], or the app showing the form ([visible]). It
  /// counts foreground time only: it pauses while the app is in the background
  /// and resumes with the time left.
  void _arm(int ms, Set<String> endsOn, {bool visible = false}) {
    _clearDeadline();
    _waitingFor = endsOn;
    _waitingForVisible = visible;
    _deadlineLeft = Duration(milliseconds: ms);
    _foreground.addListener(_syncDeadlineClock);
    _syncDeadlineClock();
  }

  // The LeadFormView instances that report themselves on screen. The bound on
  // showing a ready form counts only while at least one does.
  final Set<Object> _viewsOnScreen = <Object>{};
  bool get _viewOnScreen => _viewsOnScreen.isNotEmpty;

  bool get _deadlineArmed => _waitingFor.isNotEmpty || _waitingForVisible;

  void _runDeadline() {
    _deadlineResumedAt = _deadlineClock();
    _deadline = _timer(_deadlineLeft, _onDeadline);
  }

  /// Runs the deadline's clock while the app is in the foreground and, for the
  /// visible bound, only while the form's view is on screen (mounted in the
  /// route on top, with TickerMode on, as LeadFormView reports it) and the
  /// app's last setVisible report is not false; pauses it otherwise and resumes
  /// with the time left.
  void _syncDeadlineClock() {
    if (!_deadlineArmed || _disposed) return;
    final running = _foreground.value &&
        (!_waitingForVisible ||
            (_viewOnScreen && _appReportedVisible != false));
    if (running) {
      if (_deadline == null) _runDeadline();
    } else if (_deadline != null) {
      _deadline!.cancel();
      _deadline = null;
      final left = _deadlineLeft - (_deadlineClock() - _deadlineResumedAt);
      _deadlineLeft = left.isNegative ? Duration.zero : left;
    }
  }

  void _clearDeadline() {
    _deadline?.cancel();
    _deadline = null;
    _waitingFor = const <String>{};
    _waitingForVisible = false;
    _foreground.removeListener(_syncDeadlineClock);
  }

  /// The page did not answer a handshake step in time. Nothing on it can be
  /// trusted to arrive, so the view is destroyed; a retry loads the form again
  /// and a viewer's open survives.
  void _onDeadline() {
    final visible = _waitingForVisible;
    _clearDeadline();
    if (_disposed || _ended) return;
    if (visible) {
      // Ready, but the app never showed it. The page is alive: retry() shows
      // it again without a reload.
      if (_state.value is! LeadFormReadyToShow) return;
      _log('Lead form was ready but not shown in time');
      _visibleTimedOut = true;
      _set(LeadFormFailed(_contract.handshakeTimeoutErrorCode, true));
      return;
    }
    if (_state.value is LeadFormActivating) _pendingOpen = true;
    final code = _contract.handshakeTimeoutErrorCode;
    final retryable = !_contract.finalErrorKeys.contains(code);
    _log('Lead form handshake deadline passed ($code)');
    _endLookup();
    if (!retryable) {
      _failTerminal(code);
      return;
    }
    _loadFailed = true;
    _set(LeadFormFailed(code, true));
    unawaited(_destroySurface());
  }

  void _set(LeadFormState next) {
    // Disposed is final: a listener may dispose the form while it publishes,
    // and whatever the caller does next must not overwrite that.
    if (_disposed && next is! LeadFormDisposed) return;
    _state.value = next;
    _syncBackHandled();
  }

  void _syncBackHandled() {
    _backHandled.value = _handlesBack;
  }

  bool get _ended {
    final s = _state.value;
    return s is LeadFormExpired ||
        s is LeadFormDisposed ||
        (s is LeadFormFailed && !s.retryable);
  }

  /// The launch URL with the instance and the channel in its fragment (a
  /// fragment is never sent to a server). The preparation token never goes in
  /// the URL.
  Uri _launchUrlWithIdentity() {
    final base = _launch.launchUrl.removeFragment().toString();
    final instance = Uri.encodeQueryComponent(formInstanceId);
    final channel = Uri.encodeQueryComponent(_channel);
    return Uri.parse('$base#instanceId=$instance&channel=$channel');
  }

  Future<void> _createSurface() async {
    // A new native surface is a new generation, so the widget always recreates
    // its platform view, even when no frame saw the surface go away.
    final generation = ++_surfaceGeneration;
    final surfaceId = _surfaceId;
    _surfaceStarted = true;
    _surfaceDestroyed = false;
    // The subscription holds the controller only weakly, so a controller the
    // app drops can be finalized (and its view destroyed).
    _events ??= _surface.events.listen(_forwardWeakly(WeakReference(this)));
    _arm(_contract.bridgeReadyTimeoutMs, const {'bridge_ready'});
    final launchUrl = _launchUrlWithIdentity();
    // The form load time runs from the latest load of the page to its
    // `prepared`: each reload or retry restarts it.
    _formLoadStart = _monotonic();
    _formLoadMs = null;
    try {
      await _surface.create(surfaceId, launchUrl);
    } catch (e) {
      // A late answer for a view already replaced (a retry) changes nothing.
      if (_disposed || generation != _surfaceGeneration) return;
      _log('Lead form surface not created (${e.runtimeType})');
      // Only a web view the device itself cannot create (not one creative's
      // refused address) means no form can open here: stop declaring support,
      // so no more forms are served that would fail the same way.
      if (e is PlatformException && e.code == 'create_failed') {
        if (LeadFormSurface.markUnavailable()) {
          _warn('Lead Generation is off until the app restarts: this device '
              'could not create the form view');
        }
      }
      _failTerminal('surface_unavailable');
      return;
    }
    if (generation != _surfaceGeneration || _disposed || _surfaceDestroyed) {
      // Replaced, disposed or failed while the view was being created: do not
      // leak it.
      unawaited(
          _surface.destroy(surfaceId).then((_) {}, onError: (Object _) {}));
      return;
    }
    _surfaceFinalizer.attach(
        this, (surface: _surface, id: surfaceId, events: _events),
        detach: this);
    _surfaceReady.value = true;
  }

  Future<void> _destroySurface() async {
    if (!_surfaceStarted || _surfaceDestroyed) return;
    _surfaceDestroyed = true;
    _surfaceReady.value = false;
    _surfaceFinalizer.detach(this);
    // A destroyed view no longer holds a hidden place.
    _registry?.placeFreed();
    try {
      await _surface.destroy(_surfaceId);
    } catch (_) {
      // The view is going away either way.
    }
  }

  Future<void> _restartAfterLoadFailure() async {
    _loadFailed = false;
    await _destroySurface();
    if (_disposed) return;
    // A fresh bridge state for the new page, on the same channel: the old page
    // was destroyed, so nothing can still be talking on it.
    _session = BridgeSession(
        instanceId: _descriptor.formInstanceId,
        channel: _channel,
        contract: _contract,
        receiptKey: _receiptKeyOf(_descriptor));
    _activateSent = false;
    _activatedReceived = false;
    _submittedReceived = false;
    _visibleOnWire = false;
    _syncBackHandled();
    _activation = null;
    _websiteLinkHanded = false;
    _websiteClickPending = false;
    _endLookup();
    // A form nobody opened yet takes a hidden place again, or waits for one.
    if (!_pendingOpen &&
        !_everVisible &&
        _registry?.mayPrepare(this) == false) {
      _surfaceStarted = false;
      _set(const LeadFormIdle());
      _registry?.queue(this);
      return;
    }
    _surfaceStarted = true;
    _surfaceDestroyed = false;
    _set(const LeadFormPreparing());
    // A listener may have disposed, expired or failed the form meanwhile.
    if (_disposed || _state.value is! LeadFormPreparing) return;
    await _createSurface();
  }

  void _failTerminal(String code) {
    if (_disposed) return;
    _clearDeadline();
    _pendingOpen = false;
    _set(LeadFormFailed(code, false));
    unawaited(_destroySurface());
  }

  void _onSurfaceEvent(SurfaceEvent event) {
    if (_disposed || event.id != _surfaceId || _surfaceDestroyed) return;
    switch (event.kind) {
      case SurfaceEventKind.message:
        final text = event.text;
        if (text != null) _onMessage(text);
      case SurfaceEventKind.renderGone:
        if (_activatedReceived) {
          _failTerminal('renderer_gone');
        } else {
          // Before the form opened nothing is lost: retry() recreates the view
          // and loads the form again, as after a load failure. A viewer who had
          // already tapped still gets the form once it is prepared again.
          if (_state.value is LeadFormActivating) _pendingOpen = true;
          _clearDeadline();
          _loadFailed = true;
          _set(const LeadFormFailed('renderer_gone', true));
          unawaited(_destroySurface());
        }
      case SurfaceEventKind.loadFailed:
        _onLoadFailed(event.failure ?? const LoadFailure.network());
    }
  }

  // The codes are the Android SDK's. The SDK's own guard block is always
  // terminal. Past the first accepted bridge_ready no second main-frame load
  // can happen, so any other load error is not about the form on screen.
  void _onLoadFailed(LoadFailure failure) {
    if (_ended) return;
    if (failure.kind == LoadFailureKind.blocked) {
      _failTerminal('navigation_blocked');
      return;
    }
    if (_session.bridgeReadyCount > 0) return;
    if (_state.value is LeadFormFailed) return;
    if (failure.kind == LoadFailureKind.http &&
        failure.httpStatus != null &&
        failure.httpStatus! >= 400 &&
        failure.httpStatus! < 500 &&
        // 408 (timeout) and 429 (rate_limited: a pod at its in-flight cap) are
        // transient by contract: they fall through to temporary_failure.
        failure.httpStatus != 408 &&
        failure.httpStatus != 429) {
      _failTerminal('form_not_available');
      return;
    }
    _clearDeadline();
    if (_state.value is LeadFormActivating) _pendingOpen = true;
    _loadFailed = true;
    _set(const LeadFormFailed('temporary_failure', true));
    // The page never became a form: drop its view and free its hidden place;
    // retry() loads the form in a fresh one.
    unawaited(_destroySurface());
  }

  void _onMessage(String text) {
    final received = _session.accept(text);
    switch (received) {
      case BridgeRefused(:final reason):
        _log('Lead form message refused: ${reason.name}');
        // A page whose bridge_ready the SDK refuses (an unknown bridge version
        // or an invalid payload) can never be driven: end the form now rather
        // than wait for a deadline.
        if (reason == BridgeRefusal.afterDispose) return;
        final type = _messageType(text);
        // A bridge_ready the SDK refuses, or the very answer the current step
        // waits for refused: it will never come in a usable form, so end now
        // rather than wait out the deadline.
        if (type == 'bridge_ready' || _waitingFor.contains(type)) {
          _failTerminal('bridge_error');
        }
      case BridgeMessage(:final type, :final payload):
        try {
          _handle(type, payload);
        } catch (e) {
          _log('Lead form message handler failed (${e.runtimeType})');
        }
    }
  }

  /// The `type` [text] claims, or null. Reads only the type, never logs it.
  static String? _messageType(String text) {
    try {
      final root = jsonDecode(text);
      final type = root is Map ? root['type'] : null;
      return type is String ? type : null;
    } catch (_) {
      return null;
    }
  }

  void _handle(String type, Map<String, Object?> payload) {
    if (type == 'request_close') {
      _host.onRequestClose(this);
      return;
    }
    if (_ended) return;
    switch (type) {
      case 'bridge_ready':
        _onBridgeReady();
      case 'prepared':
        _onPrepared();
      case 'activated':
        _onActivated(payload);
      case 'prefill_applied':
        _onPrefillApplied();
      case 'prepare_failed':
        _onPrepareFailed(payload);
      case 'fatal_error':
        _onFatal(payload['errorCode'] as String);
      case 'submitting':
        if (_isVisibleState()) _set(const LeadFormSubmitting());
      case 'submit_failed':
        if (_state.value is LeadFormSubmitting) _set(const LeadFormVisible());
      case 'submitted':
        // The session accepted only this form's kind of receipt.
        final receipt = payload[_receiptKeyOf(_descriptor)] as String;
        if (_isVisibleState()) {
          _submittedReceived = true;
          _set(LeadFormSubmitted(receipt,
              DateTime.parse(payload['submittedAt'] as String).toUtc()));
        }
      case 'step_event':
        _onStepEvent(payload);
      case 'request_external_url':
        _onExternalUrl(payload);
      case 'event':
        _onEvent(payload);
      default:
        break;
    }
  }

  bool _isVisibleState() =>
      _state.value is LeadFormVisible || _state.value is LeadFormSubmitting;

  void _onBridgeReady() {
    _clearDeadline();
    if (_activatedReceived) {
      _failTerminal('reloaded');
      return;
    }
    if (_session.bridgeReadyCount > 1) {
      // The page reloaded before activation and lost its state: start the
      // preparation over.
      if (_state.value is LeadFormActivating) _pendingOpen = true;
      _activateSent = false;
      // The page reloaded by itself, so when that load started is unknown:
      // never report a duration from an earlier load.
      _formLoadStart = null;
      _formLoadMs = null;
      _set(const LeadFormPreparing());
    }
    final sent = _send('initialize', {
      'preparationToken': _launch.preparationToken,
      'presentation': presentation.wireName,
    });
    if (!sent) {
      _failTerminal('bridge_error');
      return;
    }
    _arm(_contract.preparedTimeoutMs, const {'prepared', 'prepare_failed'});
  }

  /// A retryable failure the page itself recovered from (its own retry): the
  /// view is still the one that answered, so the flow simply continues.
  bool get _pageRecovering {
    final s = _state.value;
    return s is LeadFormFailed && s.retryable && !_loadFailed;
  }

  void _onPrepared() {
    final recovering = _pageRecovering && !_activateSent;
    if (_state.value is! LeadFormPreparing && !recovering) return;
    _clearDeadline();
    final loadStart = _formLoadStart;
    if (loadStart != null) {
      _formLoadStart = null;
      final end = _monotonic();
      if (end != null) {
        _formLoadMs =
            wholeMilliseconds(loadStart.inMicroseconds, end.inMicroseconds);
      }
    }
    // Clear the pending open before listeners run: one that calls open() on
    // Prepared activates once, and so do we only if it did not.
    final openWasPending = _pendingOpen;
    _pendingOpen = false;
    _set(const LeadFormPrepared());
    if (openWasPending && !_disposed && _state.value is LeadFormPrepared) {
      _activate();
    }
  }

  void _activate() {
    // The one boundary every activation passes: a form past its deadline is
    // never activated, whatever path got here.
    if (_expired()) {
      _expire();
      return;
    }
    if (_send('activate')) {
      _activateSent = true;
      _pendingOpen = false;
      _set(const LeadFormActivating());
      _arm(_contract.activatedTimeoutMs, const {'activated', 'prepare_failed'});
    }
  }

  void _onActivated(Map<String, Object?> payload) {
    final recovering = _pageRecovering && _activateSent;
    if (_state.value is! LeadFormActivating && !recovering) return;
    _clearDeadline();
    if (recovering) _set(const LeadFormActivating());
    // A listener of that state may have closed this form (another user, or
    // surveys withdrawn): a closed form records nothing.
    if (_disposed) return;
    // The page must run the kind of form the creative carries: a survey page
    // for a lead descriptor (or the reverse) is never shown.
    final formType = payload['formType'] as String? ??
        FormExperienceType.leadGeneration.wireName;
    if (formType != _descriptor.type.wireName) {
      _log('Form refused: the page runs another kind of form');
      _failTerminal('bridge_error');
      return;
    }
    _activatedReceived = true;
    if (_isSurvey) _registry?.surveyOpened(formInstanceId);
    _activation = payload;
    _stepUrls = <String, String>{};
    _requested = {
      for (final name in (payload['requestedAttributeKeys'] as List))
        if (StandardAttributeKey.fromWire(name as String) case final key?) key,
    };
    _authorizedEvents = {
      for (final e in (payload['events'] as List))
        (e as Map)['name'] as String: e['url'] as String,
    };
    if (_isSurvey) {
      // A survey asks the app for no values and exchanges no prefill: it is
      // ready as soon as it is activated.
      _requested = const <StandardAttributeKey>{};
      _enterReadyToShow();
      return;
    }
    _startPrefill();
  }

  /// A survey's step URL. Dropped for a lead form, before activation, or for a
  /// step already known.
  void _onStepEvent(Map<String, Object?> payload) {
    if (!_isSurvey || !_activatedReceived) return;
    final stepId = payload['stepId'] as String;
    _stepUrls.putIfAbsent(stepId, () => payload['url'] as String);
  }

  /// Ends a lookup in flight: whatever it answers later is discarded.
  void _endLookup() {
    _lookupId++;
    _lookupTimer?.cancel();
    _lookupTimer = null;
    _prefillDone = true;
  }

  /// Asks the app for the requested values, at most once per activation, within
  /// the contract's lookup time. Anything but a usable answer prefills nothing.
  void _startPrefill() {
    _endLookup();
    final id = _lookupId;
    _prefillDone = false;
    final provider = _valueProvider;
    if (_requested.isEmpty || provider == null) {
      _finishPrefill(id, null);
      return;
    }
    _lookupTimer = _timer(
      Duration(milliseconds: _contract.prefillLookupTimeoutMs),
      () => _finishPrefill(id, null),
    );
    try {
      provider.lookUpValues(Set.unmodifiable(_requested)).then(
        (Map<StandardAttributeKey, String>? values) =>
            _finishPrefill(id, values),
        onError: (Object e) {
          // The type only: the message may carry user data.
          _log('Lead Generation value lookup failed: ${e.runtimeType}');
          _finishPrefill(id, null);
        },
      );
    } catch (e) {
      _log('Lead Generation value lookup failed: ${e.runtimeType}');
      _finishPrefill(id, null);
    }
  }

  void _finishPrefill(int id, Map<StandardAttributeKey, String>? values) {
    if (_disposed || id != _lookupId || _prefillDone) return;
    _prefillDone = true;
    _lookupTimer?.cancel();
    _lookupTimer = null;
    if (_state.value is! LeadFormActivating) return;
    Map<String, String> accepted;
    try {
      accepted = leadFormPrefillValues(values, _requested, _contract);
    } catch (e) {
      _log('Lead Generation prefill dropped: ${e.runtimeType}');
      accepted = const <String, String>{};
    }
    if (_send('prefill', {'values': accepted})) {
      _arm(_contract.prefillAppliedTimeoutMs, const {'prefill_applied'});
    } else if (!_disposed &&
        !_surfaceDestroyed &&
        _state.value is LeadFormActivating) {
      // The form waits for a prefill that will never come: fail closed.
      _failTerminal('bridge_error');
    }
  }

  /// Fires the tracking URL of an event the activation authorized, once per
  /// event. The form never fires the creative's click or impression. Only the
  /// event name may be logged, never the URL.
  void _onEvent(Map<String, Object?> payload) {
    final name = payload['name'] as String;
    if (name == 'form_stage_reach') {
      // Once per step and form instance, with the URL the step's step_event
      // carried; the SDK never adds the step to a URL. Unknown steps and lead
      // forms are dropped, never fatal.
      final stepId = payload['stepId'] as String;
      final stepUrl = _isSurvey ? _stepUrls[stepId] : null;
      if (stepUrl != null) _fireAuthorized('form_stage_reach:$stepId', stepUrl);
      return;
    }
    final url = _authorizedEvents[name];
    if (url == null) return;
    if (name == 'website_cta_click' && !_websiteLinkHanded) {
      // Not counted until the link reaches the app: a page that reports the
      // click first is counted at the hand-off; one that never hands the link
      // (no `submitted` seen) is never counted, as the viewer went nowhere.
      _websiteClickPending = true;
      _log('Lead form website click held until the link is handed');
      return;
    }
    _fireAuthorized(name, url);
  }

  void _fireAuthorized(String name, String url) {
    if (!_fired.add(name)) return;
    try {
      // The pair of the answer that carried the form, and the form load time,
      // are added once here, so every retry sends the same address. A form
      // with no pair fires its URL as authorized.
      final timing = decisionTimingOf(_descriptor);
      _fireTracking(timing == null
          ? url
          : timing.appendedTo(url, formLoadMs: _formLoadMs));
    } catch (e) {
      _log('Lead form event not reported: $name (${e.runtimeType})');
    }
  }

  void _onPrefillApplied() {
    if (_state.value is! LeadFormActivating) return;
    _clearDeadline();
    _enterReadyToShow();
  }

  void _enterReadyToShow() {
    _set(const LeadFormReadyToShow());
    // A listener on ReadyToShow may already have shown the form (and sent
    // became_visible) or disposed it.
    if (_disposed || _state.value is! LeadFormReadyToShow) return;
    if (_visibleRequested) _becomeVisible();
    // Not shown yet (not requested, or became_visible could not be sent): the
    // bound on showing it runs, as on Android.
    if (!_disposed && _state.value is LeadFormReadyToShow) {
      _arm(visibleTimeoutMs, const <String>{}, visible: true);
    }
  }

  void _becomeVisible() {
    if (_send('became_visible')) {
      if (_waitingForVisible) _clearDeadline();
      _visibleOnWire = true;
      final first = !_everVisible;
      _everVisible = true;
      _set(const LeadFormVisible());
      // A shown form no longer holds a hidden place.
      if (first) _registry?.placeFreed();
    }
  }

  void _syncVisibility() {
    if (_visibleRequested == _visibleOnWire) return;
    if (_send(_visibleRequested ? 'became_visible' : 'became_hidden')) {
      _visibleOnWire = _visibleRequested;
      _syncBackHandled();
    }
  }

  void _onPrepareFailed(Map<String, Object?> payload) {
    // Only an answer to a step in flight: a page cannot fail a form that is
    // already shown.
    final s = _state.value;
    if (s is! LeadFormPreparing && s is! LeadFormActivating) return;
    _clearDeadline();
    final code = payload['errorCode'] as String;
    if (code == 'expired') {
      _expire();
      return;
    }
    // A code the contract marks final is never retryable, whatever the page
    // says; a code it does not list keeps the page's flag.
    final retryable = payload['retryable'] == true &&
        !_contract.finalErrorKeys.contains(code);
    _set(LeadFormFailed(code, retryable));
    // A failed form no longer holds a hidden place.
    _registry?.placeFreed();
  }

  void _onFatal(String code) {
    _clearDeadline();
    _pendingOpen = false;
    if (code == 'expired') {
      _expire();
      return;
    }
    _set(LeadFormFailed(code, false));
    unawaited(_destroySurface());
  }

  void _onExternalUrl(Map<String, Object?> payload) {
    LeadFormLinkPurpose? purpose;
    for (final p in LeadFormLinkPurpose.values) {
      if (p.wireName == payload['purpose']) purpose = p;
    }
    final url = Uri.tryParse(payload['url'] as String);
    if (purpose == null || url == null) return;
    if (purpose == LeadFormLinkPurpose.websiteCta) {
      if (!_submittedReceived) {
        _log('Lead form website link refused: no submission in this session');
        return;
      }
      _websiteLinkHanded = true;
      if (_websiteClickPending) {
        _websiteClickPending = false;
        final clickUrl = _authorizedEvents['website_cta_click'];
        if (clickUrl != null) _fireAuthorized('website_cta_click', clickUrl);
      }
    }
    _host.onOpenExternalLink(this, purpose, url);
  }

  /// Encodes and posts one app message. A message the contract refuses is not
  /// sent. A post that fails ends the form: fail closed.
  bool _send(String type, [Map<String, Object?> payload = const {}]) {
    if (_disposed || _surfaceDestroyed || !_surfaceStarted) return false;
    final String text;
    try {
      text = _session.encode(type, payload);
    } on StateError catch (e) {
      _log('Lead form message not sent: ${e.message}');
      return false;
    }
    unawaited(_surface.post(_surfaceId, text).then((_) {}, onError: (Object e) {
      if (_disposed || _surfaceDestroyed) return;
      _log('Lead form transport failed (${e.runtimeType})');
      _failTerminal('bridge_error');
    }));
    return true;
  }
}

final Stopwatch _sinceStart = Stopwatch()..start();
Duration _elapsedSinceStart() => _sinceStart.elapsed;

/// How long a ready form may wait for the app to show it, in foreground time,
/// before it fails retryably (the same bound as the iOS and Android SDKs).
const int visibleTimeoutMs = 30000;

/// SDK-internal: builds a controller over [surface] for a Lead Generation
/// descriptor. Not part of the public API (hidden from the package export).
LeadFormController buildLeadFormController({
  required LeadGenerationExperience descriptor,
  required LeadFormPresentation presentation,
  required LeadFormHost host,
  LeadFormSurface? surface,
  DateTime Function()? clock,
  Duration? Function()? monotonic,
  ValueListenable<bool>? foreground,
  Duration Function()? deadlineClock,
  String? channel,
  void Function(String)? log,
  void Function(String)? warn,
  required LeadFormValueProvider valueProvider,
  void Function(String)? fireTracking,
  LeadFormRegistry? registry,
  BridgeContract? contract,
  Timer Function(Duration, void Function())? timer,
}) =>
    buildFormController(
      descriptor: formExperienceOfLeadGeneration(descriptor),
      presentation: presentation,
      host: host,
      surface: surface,
      clock: clock,
      monotonic: monotonic,
      foreground: foreground,
      deadlineClock: deadlineClock,
      channel: channel,
      log: log,
      warn: warn,
      valueProvider: valueProvider,
      fireTracking: fireTracking,
      registry: registry,
      contract: contract,
      timer: timer,
    );

/// SDK-internal: builds a controller over [surface] for any form the SDK can
/// open. [valueProvider] is null for a form that asks the app for no values (a
/// survey). Not part of the public API (hidden from the package export).
LeadFormController buildFormController({
  required FormExperience descriptor,
  required LeadFormPresentation presentation,
  required LeadFormHost host,
  LeadFormSurface? surface,
  DateTime Function()? clock,
  Duration? Function()? monotonic,
  ValueListenable<bool>? foreground,
  Duration Function()? deadlineClock,
  String? channel,
  void Function(String)? log,
  void Function(String)? warn,
  LeadFormValueProvider? valueProvider,
  void Function(String)? fireTracking,
  LeadFormRegistry? registry,
  BridgeContract? contract,
  Timer Function(Duration, void Function())? timer,
}) =>
    LeadFormController._(
      descriptor: descriptor,
      presentation: presentation,
      host: host,
      surface: surface ?? LeadFormSurface.platform,
      clock: clock ?? DateTime.now,
      monotonic: monotonic ?? leadGenerationMonotonicNow,
      foreground: foreground ?? leadFormForeground,
      deadlineClock: deadlineClock ?? _elapsedSinceStart,
      channel: channel ?? mintBridgeChannel(),
      log: log ?? (_) {},
      warn: warn ?? log ?? (_) {},
      valueProvider: valueProvider,
      fireTracking: fireTracking ?? (_) {},
      registry: registry,
      contract: contract ?? BridgeContract.shipped,
      timer: timer ?? Timer.new,
    );

/// SDK-internal: the kind of form [controller] opens.
FormExperienceType formControllerType(LeadFormController controller) =>
    controller._descriptor.type;

/// Destroys the native view of a controller the app dropped without disposing
/// it, so a forgotten form never keeps a web view alive.
final Finalizer<
    ({
      LeadFormSurface surface,
      String id,
      StreamSubscription<SurfaceEvent>? events
    })> _surfaceFinalizer = Finalizer((s) {
  unawaited(s.events?.cancel());
  s.surface.destroy(s.id).then((_) {}, onError: (_) {});
});

/// A surface-event handler that reaches [controller] only while it is alive.
void Function(SurfaceEvent) _forwardWeakly(
        WeakReference<LeadFormController> controller) =>
    (event) => controller.target?._onSurfaceEvent(event);

/// SDK-internal: starts a prepare that waited for a hidden place. Does nothing
/// unless [controller] is still idle.
Future<void> leadFormStartQueued(LeadFormController controller) =>
    controller._prepare(force: false);

/// SDK-internal: whether [controller] is idle and waiting for a hidden place.
bool leadFormIsIdle(LeadFormController controller) =>
    !controller._disposed && controller._state.value is LeadFormIdle;

/// SDK-internal: [LeadFormView] reports whether its view of [controller]
/// (identified by [view]) is attached and on screen. Each view counts on its
/// own, so one view going away never hides another that is on screen.
void leadFormViewOnScreen(LeadFormController controller, bool onScreen,
    {Object view = _soleView}) {
  final changed = onScreen
      ? controller._viewsOnScreen.add(view)
      : controller._viewsOnScreen.remove(view);
  if (changed) controller._syncDeadlineClock();
}

const Object _soleView = Object();

/// SDK-internal: whether [controller]'s view is reported on screen. For tests.
bool leadFormViewIsOnScreen(LeadFormController controller) =>
    controller._viewOnScreen;

/// SDK-internal: the id of the native view [controller] owns.
String leadFormSurfaceId(LeadFormController controller) =>
    controller._surfaceId;

/// SDK-internal: which native surface [controller] is on; it increases every time
/// a surface is created, so a view keyed by it is recreated with the surface.
int leadFormSurfaceGeneration(LeadFormController controller) =>
    controller._surfaceGeneration;

/// SDK-internal: whether [controller]'s native view exists and can be attached.
ValueListenable<bool> leadFormSurfaceReady(LeadFormController controller) =>
    controller._surfaceReady;

/// SDK-internal: the `activated` payload of [controller] (formVersionId,
/// requestedAttributeKeys, events), or null before activation.
Map<String, Object?>? leadFormActivation(LeadFormController controller) =>
    controller._activation;

/// SDK-internal: true exactly when [controller.handleBack] would hand the press
/// to the form right now. It changes with the state and with the visibility the
/// app told the form, so [LeadFormView] listens to it rather than to the state.
ValueListenable<bool> leadFormBackHandled(LeadFormController controller) =>
    controller._backHandled;

/// SDK-internal: whether [controller] was disposed.
bool leadFormIsDisposed(LeadFormController controller) => controller._disposed;

/// SDK-internal: whether [controller] holds a native surface (created or being
/// created) that has never been shown, so it counts toward the bound on hidden
/// prepared forms. A destroyed surface (creation or load failure, restart,
/// dispose) releases its place.
bool leadFormCountsAsHidden(LeadFormController controller) =>
    !controller._disposed &&
    controller._surfaceStarted &&
    !controller._surfaceDestroyed &&
    !controller._everVisible &&
    // A failed form frees its place, as on iOS and Android.
    controller._state.value is! LeadFormFailed;

/// The `submitted` field that is a form's receipt: a survey's response id, a
/// Lead Generation form's lead id.
String _receiptKeyOf(FormExperience descriptor) =>
    identical(descriptor.type, FormExperienceType.preferenceCollector)
        ? 'responseId'
        : 'leadId';
