import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'lead_form_controller.dart';
import 'secure_form_surface.dart';

/// Shows the native secure form view of a [LeadFormController].
///
/// The native view belongs to the controller: it is created by
/// [LeadFormController.prepare] or [LeadFormController.open] and destroyed by
/// [LeadFormController.dispose]. This widget only attaches it, so a rebuild
/// never recreates the form and never loses what the viewer typed. Until the
/// native view exists (and after it is gone) the widget is empty.
///
/// Platform views exist on Android and iOS only; on any other platform the
/// widget is empty.
class LeadFormView extends StatefulWidget {
  const LeadFormView({
    super.key,
    required this.controller,
    this.gestureRecognizers = const <Factory<OneSequenceGestureRecognizer>>{},
  });

  final LeadFormController controller;

  /// Gestures the form claims before the widgets around it. Inside a scrolling
  /// list or a draggable sheet, pass an eager recognizer so a drag on the form
  /// scrolls the form and not the list:
  /// `{Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)}`.
  /// The default (none) lets the surrounding scrollable win vertical drags.
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;

  @override
  State<LeadFormView> createState() => _LeadFormViewState();
}

class _LeadFormViewState extends State<LeadFormView> {
  late ValueListenable<bool> _ready;

  @override
  void initState() {
    super.initState();
    _ready = leadFormSurfaceReady(widget.controller);
  }

  @override
  void didUpdateWidget(LeadFormView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _ready = leadFormSurfaceReady(widget.controller);
      leadFormViewOnScreen(oldWidget.controller, false, view: this);
      leadFormViewOnScreen(widget.controller, _onScreen, view: this);
    }
  }

  bool _onScreen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // On screen: mounted, in the route on top, and with TickerMode on (off for
    // a covered parent route, a CupertinoTabScaffold tab out of view, or a
    // Visibility that keeps state; a plain Offstage leaves it on). A view
    // scrolled out of a list or kept in an IndexedStack is not detected: the
    // app reports it with setVisible(false).
    _onScreen = (ModalRoute.isCurrentOf(context) ?? true) &&
        // ignore: deprecated_member_use
        TickerMode.of(context);
    leadFormViewOnScreen(widget.controller, _onScreen, view: this);
  }

  @override
  void dispose() {
    leadFormViewOnScreen(widget.controller, false, view: this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only this PopScope rebuilds when back handling changes: the platform view
    // below sits in the child, which the state listener never rebuilds.
    return ValueListenableBuilder<bool>(
      valueListenable: leadFormBackHandled(widget.controller),
      child: _surface(context),
      // Back goes to the form only while its view is on screen.
      builder: (context, handled, child) => PopScope(
        canPop: !(handled && _onScreen),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) widget.controller.handleBack();
        },
        child: child!,
      ),
    );
  }

  Widget _surface(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _ready,
      builder: (context, ready, _) {
        if (!ready) return const SizedBox.shrink();
        // Read together, when the surface became ready: a retry that loads the
        // form again replaces both the native view's id and its generation.
        final id = leadFormSurfaceId(widget.controller);
        final generation = leadFormSurfaceGeneration(widget.controller);
        final params = <String, Object?>{'id': id, 'generation': generation};
        // The generation is part of the key: a replacement native surface (a
        // retry after a load failure) always gets a new platform view.
        final key = ValueKey<String>('admoai_lead_form_${id}_$generation');
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          return AndroidView(
            key: key,
            viewType: PlatformLeadFormSurface.viewType,
            creationParams: params,
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: widget.gestureRecognizers,
          );
        }
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
          return UiKitView(
            key: key,
            viewType: PlatformLeadFormSurface.viewType,
            creationParams: params,
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: widget.gestureRecognizers,
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}
