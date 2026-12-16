import 'bridge_protocol.dart';
import 'lead_form_controller.dart';

/// The live [LeadFormController]s of one `AdMoai` instance: it bounds how many
/// hidden forms are loaded at once and closes every one when the user or the
/// value provider changes. Holds weak references, so it never keeps a form
/// alive. Internal: not exported.
class LeadFormRegistry {
  LeadFormRegistry({BridgeContract? contract})
      : _contract = contract ?? BridgeContract.shipped;

  final BridgeContract _contract;
  final List<WeakReference<LeadFormController>> _controllers = [];

  // Prepares that found every hidden place taken, oldest first.
  final List<WeakReference<LeadFormController>> _waiting = [];

  // The surveys (form instance ids) this instance opened. The serve deadline
  // no longer ends a new controller for one of them: the engine's clock
  // decides, and its page says when the session has ended (PC-BR-164).
  final Set<String> _openedSurveys = {};

  /// Remembers that the survey [formInstanceId] was opened here.
  void surveyOpened(String formInstanceId) =>
      _openedSurveys.add(formInstanceId);

  /// Whether this instance opened the survey [formInstanceId] before.
  bool wasSurveyOpened(String formInstanceId) =>
      _openedSurveys.contains(formInstanceId);

  /// Forgets every survey opened here (the app withdrew surveys).
  void forgetOpenedSurveys() => _openedSurveys.clear();

  /// Adds [controller], forgetting those that are gone or disposed.
  void register(LeadFormController controller) {
    _controllers.removeWhere((r) {
      final c = r.target;
      return c == null || leadFormIsDisposed(c);
    });
    _controllers.add(WeakReference(controller));
  }

  /// Forgets [controller] (it was disposed).
  void remove(LeadFormController controller) {
    _controllers.removeWhere((r) => identical(r.target, controller));
    _waiting.removeWhere((r) => identical(r.target, controller));
    placeFreed();
  }

  /// [controller] asked to prepare while every hidden place was taken: it
  /// starts, in the order of asking, when a place frees.
  void queue(LeadFormController controller) {
    if (_waiting.any((r) => identical(r.target, controller))) return;
    _waiting.add(WeakReference(controller));
  }

  /// A hidden place may have freed (a form was shown, lost its view or was
  /// disposed): starts the oldest waiting prepares that now fit.
  void placeFreed() {
    while (_waiting.isNotEmpty) {
      final next = _waiting.first.target;
      if (next == null || !leadFormIsIdle(next)) {
        _waiting.removeAt(0);
        continue;
      }
      if (!mayPrepare(next)) return;
      _waiting.removeAt(0);
      // Marks it preparing before it first yields, so the next check counts it.
      leadFormStartQueued(next).catchError((Object _) {});
    }
  }

  /// True when nothing is registered.
  bool get isEmpty => _controllers.isEmpty;

  /// True when [controller] may load now: fewer other hidden loaded forms than
  /// the contract allows. A form that is refused stays idle; the viewer's tap
  /// loads it anyway.
  bool mayPrepare(LeadFormController controller) {
    final hidden = _live()
        .where((c) => !identical(c, controller) && leadFormCountsAsHidden(c))
        .length;
    return hidden < _contract.maxHiddenPreparedForms;
  }

  /// Disposes every live controller.
  void disposeAll() {
    final live = _live();
    _controllers.clear();
    _waiting.clear();
    // Another person, or none: never reopen what the last one answered.
    _openedSurveys.clear();
    for (final c in live) {
      // dispose() marks the controller disposed before it first yields.
      c.dispose().catchError((Object _) {});
    }
  }

  /// Forgets every controller without disposing them.
  /// Disposes the registered controllers [test] selects, leaving the others.
  void disposeWhere(bool Function(LeadFormController) test) {
    final chosen = _live().where(test).toList();
    _controllers.removeWhere((r) => chosen.any((c) => identical(r.target, c)));
    _waiting.removeWhere((r) => chosen.any((c) => identical(r.target, c)));
    for (final c in chosen) {
      c.dispose().catchError((Object _) {});
    }
  }

  void clear() {
    _controllers.clear();
    _waiting.clear();
  }

  List<LeadFormController> _live() => [
        for (final r in _controllers)
          if (r.target case final c?) c,
      ];
}
