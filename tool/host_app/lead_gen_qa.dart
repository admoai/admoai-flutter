import 'dart:async';
import 'dart:convert';

import 'package:admoai/admoai.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'qa_touch_overlay.dart';

/// The placement the Lead Generation QA round requests:
/// `--dart-define=QA_PLACEMENT=<key>` names the test organization's placement
/// in the environment `ADMOAI_BASE_URL` points at. The default is the local
/// mock seed's.
const String qaPlacementKey = String.fromEnvironment(
  'QA_PLACEMENT',
  defaultValue: 'sdk_ie_lead_generation',
);

/// Fixed values the "Prefill" switch offers, so a run can be compared by eye.
/// `--dart-define=QA_SURVEYS=off` starts the screen with surveys undeclared
/// (the app sends today's lead-only request); on by default.
const bool qaSurveysOn = String.fromEnvironment('QA_SURVEYS') != 'off';

/// `--dart-define=QA_TOUCHES=off` hides the tap marks; on by default.
const bool qaTouchesOn = String.fromEnvironment('QA_TOUCHES') != 'off';

const Map<StandardAttributeKey, String> qaPrefillValues = {
  StandardAttributeKey.fullName: 'Alex Rider',
  StandardAttributeKey.email: 'alex@example.invalid',
  StandardAttributeKey.phone: '+56 9 1234 5678',
};

/// Prefill on offers fullName, email and phone; off is the empty provider.
class QaPrefillProvider implements LeadFormValueProvider {
  const QaPrefillProvider({required this.prefill});

  final bool prefill;

  @override
  Set<StandardAttributeKey> get availableKeys =>
      prefill ? qaPrefillValues.keys.toSet() : const <StandardAttributeKey>{};

  @override
  Future<Map<StandardAttributeKey, String>> lookUpValues(
    Set<StandardAttributeKey> keys,
  ) async {
    if (!prefill) return const {};
    return {
      for (final entry in qaPrefillValues.entries)
        if (keys.contains(entry.key)) entry.key: entry.value,
    };
  }
}

class LeadGenQaApp extends StatelessWidget {
  const LeadGenQaApp({super.key, required this.sdk, required this.baseUrl});

  final AdMoai sdk;
  final String baseUrl;

  @override
  Widget build(BuildContext context) => MaterialApp(
        // Every tap is marked on screen, so a recording of a scripted run
        // shows what each step acted on (QA_TOUCHES=off hides the marks).
        builder: (context, child) => qaTouchesOn
            ? QaTouchOverlay(child: child ?? const SizedBox.shrink())
            : child ?? const SizedBox.shrink(),
        home: LeadGenQaScreen(sdk: sdk, baseUrl: baseUrl),
      );
}

/// The Lead Generation QA screen: request [qaPlacementKey], draw the
/// native creative, and on tap fire the click, `open()` and show the form, as
/// in the README "Lead Generation" how-to.
class LeadGenQaScreen extends StatefulWidget {
  const LeadGenQaScreen({super.key, required this.sdk, required this.baseUrl});

  final AdMoai sdk;
  final String baseUrl;

  @override
  State<LeadGenQaScreen> createState() => _LeadGenQaScreenState();
}

class _LeadGenQaScreenState extends State<LeadGenQaScreen>
    implements LeadFormHost {
  bool _prefill = true;
  bool _optIn = true;

  // The survey declaration (Preference Collector), as the README's one line.
  bool _surveys = qaSurveysOn;

  bool _requesting = false;
  bool _requested = false;
  String _requestJson = '(no request yet)';
  String? _requestError;
  Creative? _creative;
  LeadFormController? _controller;
  bool _formShown = false;

  // Inline: the form opens inside this scrolling list, as the README's inline
  // card does, instead of a full-screen route.
  bool _inline = false;

  @override
  void initState() {
    super.initState();
    _applyOptIn();
  }

  @override
  void didUpdateWidget(LeadGenQaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Flutter reuses this State for another SDK: the controller belongs to the
    // old one, so release it and opt the new one in.
    if (oldWidget.sdk != widget.sdk) {
      _releaseController();
      _creative = null;
      _requested = false;
      _applyOptIn();
    }
  }

  @override
  void dispose() {
    _releaseController();
    super.dispose();
  }

  /// Declares (or withdraws) the Lead Generation opt-in with the provider the
  /// switches describe. A new provider closes the forms opened with the old one.
  void _applyOptIn() {
    _applyLeadOptIn();
    _applySurveys();
  }

  /// The Lead Generation opt-in and its prefill. Replacing the provider closes
  /// open lead forms, so the surveys switch never calls this.
  void _applyLeadOptIn() {
    if (_optIn) {
      widget.sdk.enableInteractiveExperiences(
        QaPrefillProvider(prefill: _prefill),
      );
    } else {
      widget.sdk.disableInteractiveExperiences();
    }
  }

  /// The survey declaration only: open lead forms stay open.
  void _applySurveys() {
    if (_surveys) {
      widget.sdk.enablePreferenceCollector();
    } else {
      widget.sdk.disablePreferenceCollector();
    }
  }

  void _onControllerState() {
    if (mounted) setState(() {});
  }

  void _releaseController() {
    final old = _controller;
    _controller = null;
    _formShown = false;
    if (old != null) {
      old.state.removeListener(_onControllerState);
      old.setVisible(false);
      unawaited(old.dispose());
    }
  }

  void _adopt(LeadFormController controller) {
    _controller = controller;
    controller.state.addListener(_onControllerState);
  }

  LeadFormController? _newController(Creative creative) =>
      widget.sdk.createFormController(
        creative,
        presentation: LeadFormPresentation.fullScreen,
        host: this,
      );

  Future<void> _request() async {
    if (_requesting) return;
    setState(() {
      _requesting = true;
      _requestError = null;
    });
    _releaseController();
    _applyOptIn();
    final request = widget.sdk
        .createRequestBuilder()
        .addPlacement(key: qaPlacementKey)
        .build();
    Creative? creative;
    String json = const JsonEncoder.withIndent('  ').convert(request.toJson());
    String? error;
    try {
      final response = await widget.sdk.requestAds(request);
      json = _sentRequest(response, fallback: json);
      final decision = response.body.data?.firstOrNull;
      if (decision != null && !decision.isNoAd) {
        for (final candidate in decision.creatives ?? const <Creative>[]) {
          if (candidate.formExperience != null) {
            creative = candidate;
            break;
          }
        }
      }
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    LeadFormController? controller;
    if (creative != null) controller = _newController(creative);
    // A form this app cannot open (its type no longer declared, or no secure
    // view) is never shown or counted: the README's rule.
    if (controller == null) creative = null;
    if (controller != null) _adopt(controller);
    setState(() {
      _requesting = false;
      _requested = true;
      _requestJson = json;
      _requestError = error;
      _creative = creative;
    });
    if (creative != null) {
      final shown = creative;
      unawaited(controller?.prepare());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_creative, shown)) {
          widget.sdk.fireImpression(shown.tracking);
        }
      });
    }
  }

  /// The exact headers and body the SDK sent for the last request, read from
  /// the response, so the opt-in keys and `X-Decision-Version` are visible.
  String _sentRequest(APIResponse<DecisionResponse> response,
      {required String fallback}) {
    final sent = response.response.request;
    if (sent == null) return fallback;
    final version = sent.headers['X-Decision-Version'];
    var body = fallback;
    try {
      final raw = (sent as dynamic).body as String;
      body = const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      // Not a plain request: keep the builder's JSON.
    }
    return 'X-Decision-Version: ${version ?? '(none)'}\n$body';
  }

  Future<void> _onCreativeTap() async {
    final creative = _creative;
    if (creative == null || _formShown) return;
    var controller = _controller;
    final current = controller?.state.value;
    final reusable = controller != null &&
        current is! LeadFormDisposed &&
        current is! LeadFormExpired &&
        !(current is LeadFormFailed && !current.retryable);
    if (!reusable) {
      // A new controller on the same creative: this is how the QA round
      // re-opens a form that was already sent.
      _releaseController();
      controller = _newController(creative);
      if (controller == null) {
        setState(() {});
        return;
      }
      _adopt(controller);
    }
    final active = controller;
    // The README's tap rule: open() first, read the state, then fire the click
    // only when a form will open. A retryable failure retries here.
    unawaited(active.open());
    final opened = active.state.value;
    if (opened is LeadFormExpired ||
        opened is LeadFormDisposed ||
        (opened is LeadFormFailed && !opened.retryable)) {
      // Nothing opens, no click: the status line names the outcome.
      setState(() {});
      return;
    }
    widget.sdk.fireClick(creative.tracking); // the SDK never fires it
    _formShown = true;
    if (_inline) {
      setState(() {});
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (routeContext) => _QaFormSurface(
        controller: active,
        inline: false,
        onClose: () => Navigator.of(routeContext).maybePop(),
      ),
    ));
    // The form is gone: by its close button, Back or the host's pop.
    _formShown = false;
    if (!mounted || !identical(_controller, active)) return;
    final state = active.state.value;
    final keepForRetry = state is LeadFormFailed && state.retryable;
    if (!keepForRetry) {
      // The status keeps showing LeadFormDisposed until the next tap.
      active.setVisible(false);
      unawaited(active.dispose());
    }
    setState(() {});
  }

  @override
  void onRequestClose(LeadFormController controller) {
    if (_inline) {
      _closeInline();
      return;
    }
    // Pop the form's own route; maybePop() would run Back handling,
    // which the visible form intercepts.
    if (mounted && _formShown) Navigator.of(context).pop();
  }

  /// The inline card's own close: collapse it and release the form.
  void _closeInline() {
    final active = _controller;
    if (!mounted || !_formShown || active == null) return;
    _formShown = false;
    active.setVisible(false);
    unawaited(active.dispose());
    setState(() {});
  }

  @override
  void onOpenExternalLink(
    LeadFormController controller,
    LeadFormLinkPurpose purpose,
    Uri url,
  ) {
    // The link reaches the app, never the form: the QA screen only names it.
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text('link: ${purpose.name} -> $url')),
    );
  }

  String _statusText() {
    final controller = _controller;
    if (controller == null) return 'state: none';
    final state = controller.state.value;
    final base = 'state: ${state.runtimeType}';
    if (state is LeadFormFailed) {
      return '$base\ncode: ${state.errorCode} retryable: ${state.retryable}';
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final state = controller?.state.value;
    final canRetry = state is LeadFormFailed && state.retryable;
    return Scaffold(
      appBar: AppBar(title: const Text('Lead Generation QA')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Base URL: ${widget.baseUrl}\nPlacement: $qaPlacementKey'),
          SwitchListTile(
            key: const Key('qa-prefill'),
            title: const Text('Prefill'),
            value: _prefill,
            onChanged: (value) => setState(() {
              _prefill = value;
              _applyOptIn();
            }),
          ),
          SwitchListTile(
            key: const Key('qa-inline'),
            title: const Text('Inline (in this list)'),
            value: _inline,
            onChanged: _formShown ? null : (v) => setState(() => _inline = v),
          ),
          SwitchListTile(
            key: const Key('qa-optin'),
            title: const Text('Opt-in'),
            value: _optIn,
            onChanged: (value) => setState(() {
              _optIn = value;
              _applyLeadOptIn();
            }),
          ),
          SwitchListTile(
            key: const Key('qa-surveys'),
            title: const Text('Surveys declared'),
            value: _surveys,
            onChanged: (value) => setState(() {
              _surveys = value;
              _applySurveys();
            }),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: const Key('qa-request'),
                onPressed: _requesting ? null : () => unawaited(_request()),
                child: const Text('Request'),
              ),
              if (canRetry)
                OutlinedButton(
                  key: const Key('qa-retry'),
                  onPressed: () => unawaited(controller?.retry()),
                  child: const Text('Retry'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _statusText(),
            key: const Key('qa-status'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (_requestError != null) Text('request failed: $_requestError'),
          const SizedBox(height: 8),
          _buildCreative(context),
          if (_inline && _formShown && controller != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 480,
              child: _QaFormSurface(
                key: ValueKey(controller),
                controller: controller,
                inline: true,
                onClose: _closeInline,
              ),
            ),
          ],
          const SizedBox(height: 16),
          SelectableText(_requestJson, key: const Key('qa-request-json')),
        ],
      ),
    );
  }

  Widget _buildCreative(BuildContext context) {
    final creative = _creative;
    if (creative == null) {
      return Card(
        key: const Key('qa-creative'),
        child: ListTile(
          title: Text(_requested ? 'No ad' : 'Tap Request'),
        ),
      );
    }
    final offered = _controller != null;
    return Card(
      key: const Key('qa-creative'),
      child: InkWell(
        onTap: offered ? () => unawaited(_onCreativeTap()) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final content in creative.contents)
                if (content.type == 'image' && content.value is String)
                  Image.network(
                    content.value as String,
                    height: 160,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stack) =>
                        Text('image: ${content.value}'),
                  )
                else
                  Text('${content.key}: ${content.value}'),
              if (!offered)
                const Text('form not offered: no controller for this creative'),
            ],
          ),
        ),
      ),
    );
  }
}

/// The form on screen, as a full-screen route. It reports the
/// real visibility to the controller, as the README's `_LeadFormRoute` does.
class _QaFormSurface extends StatefulWidget {
  const _QaFormSurface({
    super.key,
    required this.controller,
    required this.inline,
    required this.onClose,
  });

  final LeadFormController controller;
  final bool inline;
  final VoidCallback onClose;

  @override
  State<_QaFormSurface> createState() => _QaFormSurfaceState();
}

class _QaFormSurfaceState extends State<_QaFormSurface> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.setVisible(true);
    });
  }

  @override
  void dispose() {
    widget.controller.setVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The Scaffold resizes for the keyboard; the form draws its own close.
    // As in the README: a loading UI until the form is visible, Try again on a
    // retryable failure, and the route closes itself on a state that ends it.
    final body = Stack(fit: StackFit.expand, children: [
      LeadFormView(
        controller: widget.controller,
        // Inside the list, a drag on the form scrolls the form.
        gestureRecognizers: widget.inline
            ? {
                Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new)
              }
            : const <Factory<OneSequenceGestureRecognizer>>{},
      ),
      ValueListenableBuilder<LeadFormState>(
        valueListenable: widget.controller.state,
        builder: (context, state, _) {
          final ended = state is LeadFormExpired ||
              state is LeadFormDisposed ||
              (state is LeadFormFailed && !state.retryable);
          if (ended) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) widget.onClose();
            });
          }
          return switch (state) {
            LeadFormVisible() ||
            LeadFormSubmitting() ||
            LeadFormSubmitted() =>
              const SizedBox.shrink(),
            LeadFormFailed(retryable: true, :final errorCode) => ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('code: $errorCode'),
                    TextButton(
                      onPressed: () => unawaited(widget.controller.retry()),
                      child: const Text('Try again'),
                    ),
                    TextButton(
                      onPressed: widget.onClose,
                      child: const Text('Close'),
                    ),
                  ]),
                ),
              ),
            _ => ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text('${state.runtimeType}'),
                    TextButton(
                      onPressed: widget.onClose,
                      child: const Text('Close'),
                    ),
                  ]),
                ),
              ),
          };
        },
      ),
    ]);
    return widget.inline ? body : Scaffold(body: SafeArea(child: body));
  }
}
