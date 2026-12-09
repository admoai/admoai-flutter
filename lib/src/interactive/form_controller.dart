/// The general form entry point's rule: which creatives an app may open a form
/// for, and why not when it may not. `AdMoai.createFormController` applies it.
library;

import '../models/form_experience.dart';

/// Why the general entry point gives no controller for a creative.
enum FormControllerRefusal {
  /// The creative carries no form this SDK can open: an ordinary creative, an
  /// unknown type, or a malformed descriptor.
  noForm('the creative has no form this SDK can open'),

  /// The app has not declared that it shows this kind of form.
  typeNotDeclared('the app has not declared that it shows this kind of form'),

  /// The device has no secure form view.
  deviceCannotHost('this device cannot host the secure form view');

  /// What the integration log says.
  final String reason;

  const FormControllerRefusal(this.reason);
}

/// SDK-internal: null when the app may open [form], else why not. A lead form
/// needs the Lead Generation opt-in ([leadFormsDeclared]); a survey needs the
/// survey declaration ([surveysDeclared]); either needs [canHost].
FormControllerRefusal? formControllerRefusal({
  required FormExperience? form,
  required bool leadFormsDeclared,
  required bool surveysDeclared,
  required bool canHost,
}) {
  if (form == null) return FormControllerRefusal.noForm;
  final declared = identical(form.type, FormExperienceType.leadGeneration)
      ? leadFormsDeclared
      : identical(form.type, FormExperienceType.preferenceCollector) &&
          surveysDeclared;
  if (!declared) return FormControllerRefusal.typeNotDeclared;
  if (!canHost) return FormControllerRefusal.deviceCannotHost;
  return null;
}
