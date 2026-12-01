/// SDK-internal: whether the app is in the foreground, for the Lead Generation
/// handshake and visibility deadlines, which count foreground time only. A
/// viewer who switches apps while a form loads must not come back to a
/// failure. Internal: not exported.
library;

import 'package:flutter/widgets.dart';

/// True while the app is in the foreground (resumed or inactive); false while
/// it is hidden, paused or detached (in the background, or the device locked).
final ValueNotifier<bool> leadFormForeground = ValueNotifier<bool>(true);

AppLifecycleListener? _listener;

/// Starts following the app's lifecycle. Safe to repeat. Does nothing before
/// the Flutter binding exists (then the app counts as in the foreground).
void watchLeadFormForeground() {
  if (_listener != null) return;
  try {
    WidgetsBinding.instance; // throws before the binding is initialized
    _listener = AppLifecycleListener(onStateChange: (state) {
      leadFormForeground.value = state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    });
  } catch (_) {
    // No binding yet: deadlines run as if in the foreground.
  }
}
