/// The general form descriptor of a creative: any form this SDK can open (a
/// Lead Generation form or a Preference Collector survey), read beside the
/// closed [InteractiveExperience] type, which keeps reading a survey as
/// [UnsupportedInteractiveExperience].
library;

import '../decision_timing.dart' show copyDecisionTiming;
import '../interactive/bridge_protocol.dart' show BridgeContract;
import 'interactive_experience.dart';

/// The kind of form a creative opens, and the experience types an app declares
/// it shows. Open on purpose: a future type is a new constant, never a new case
/// of a closed type, so no switch in an app's code stops compiling.
final class FormExperienceType {
  /// A Lead Generation form (`lead_generation`).
  static const FormExperienceType leadGeneration =
      FormExperienceType._('lead_generation');

  /// A Preference Collector survey (`preference_collector`).
  static const FormExperienceType preferenceCollector =
      FormExperienceType._('preference_collector');

  /// A Save to Wallet ad (`save_to_wallet`). Declared by the app like the types
  /// above, but never a form: the ad is an ordinary creative, and the app opens
  /// its `destination_url` in the browser.
  static const FormExperienceType saveToWallet =
      FormExperienceType._('save_to_wallet');

  /// Every type of form this SDK version can open, in request order.
  static const List<FormExperienceType> known = [
    leadGeneration,
    preferenceCollector,
  ];

  /// The exact type name sent and received on the wire.
  final String wireName;

  const FormExperienceType._(this.wireName);

  /// Exact match on the [wireName] of a form; an unknown name or `null` is `null`. Never
  /// throws.
  static FormExperienceType? fromWire(Object? value) {
    for (final type in known) {
      if (type.wireName == value) return type;
    }
    return null;
  }

  @override
  String toString() => 'FormExperienceType($wireName)';
}

/// A form the app may open for a creative: a Lead Generation form or a
/// Preference Collector survey. Present for every usable descriptor of a known
/// type, whether or not the app declared that type; whether the app may open it
/// is decided when the controller is created.
final class FormExperience {
  /// Which kind of form this is.
  final FormExperienceType type;

  final String formId;
  final String preparedVersionId;
  final String formInstanceId;

  /// UTC. After it the form can no longer be opened from this creative.
  final DateTime expiresAt;

  final Uri _launchUrl;
  final String _preparationToken;

  const FormExperience._({
    required this.type,
    required this.formId,
    required this.preparedVersionId,
    required this.formInstanceId,
    required this.expiresAt,
    required Uri launchUrl,
    required String preparationToken,
  })  : _launchUrl = launchUrl,
        _preparationToken = preparationToken;

  /// Never throws. `null` for no descriptor, an unknown type, or a malformed
  /// descriptor (the same checks that make a Lead Generation descriptor
  /// unsupported).
  static FormExperience? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    final type = FormExperienceType.fromWire(raw['type']);
    if (type == null) return null;
    if (identical(type, FormExperienceType.leadGeneration)) {
      final lead = InteractiveExperience.tryFromJson(raw);
      return lead is LeadGenerationExperience
          ? FormExperience._fromLeadGeneration(lead)
          : null;
    }
    return _tryDescriptor(type, raw);
  }

  /// The general view of an already decoded Lead Generation
  /// descriptor.
  static FormExperience _fromLeadGeneration(LeadGenerationExperience lead) {
    final launch = leadGenerationLaunch(lead);
    return FormExperience._(
      type: FormExperienceType.leadGeneration,
      formId: lead.formId,
      preparedVersionId: lead.preparedVersionId,
      formInstanceId: lead.formInstanceId,
      expiresAt: lead.expiresAt,
      launchUrl: launch.launchUrl,
      preparationToken: launch.preparationToken,
    );
  }

  static String? _nonBlank(dynamic v) =>
      v is String && v.trim().isNotEmpty ? v : null;

  static FormExperience? _tryDescriptor(FormExperienceType type, Map raw) {
    final formId = _nonBlank(raw['formId']);
    final preparedVersionId = _nonBlank(raw['preparedVersionId']);
    final formInstanceId = _nonBlank(raw['formInstanceId']);
    final token = _nonBlank(raw['preparationToken']);
    final rawUrl = raw['launchUrl'];
    final rawExpiry = raw['expiresAt'];
    final launchUrl = rawUrl is String ? Uri.tryParse(rawUrl) : null;
    final expiresAt = rawExpiry is String ? DateTime.tryParse(rawExpiry) : null;
    if (formId == null ||
        preparedVersionId == null ||
        formInstanceId == null ||
        !BridgeContract.shipped.instanceIdPattern.hasMatch(formInstanceId) ||
        token == null ||
        launchUrl == null ||
        launchUrl.scheme != 'https' ||
        launchUrl.host.isEmpty ||
        expiresAt == null) {
      return null;
    }
    return FormExperience._(
      type: type,
      formId: formId,
      preparedVersionId: preparedVersionId,
      formInstanceId: formInstanceId,
      expiresAt: expiresAt.toUtc(),
      launchUrl: launchUrl,
      preparationToken: token,
    );
  }

  @override
  String toString() => 'FormExperience(type: ${type.wireName}, '
      'formId: $formId, formInstanceId: $formInstanceId, '
      'expiresAt: ${expiresAt.toIso8601String()})';
}

/// SDK-internal: the launch URL and preparation token of [form]. Not part of
/// the public API (hidden from the package export).
({Uri launchUrl, String preparationToken}) formExperienceLaunch(
        FormExperience form) =>
    (launchUrl: form._launchUrl, preparationToken: form._preparationToken);

/// SDK-internal: the general view of [lead], carrying the same deadline and
/// decision timing bookkeeping, so a lead form opened through the general entry
/// point expires and reports exactly as one opened through the lead API.
FormExperience formExperienceOfLeadGeneration(LeadGenerationExperience lead) {
  final form = FormExperience._fromLeadGeneration(lead);
  copyFormDeadline(lead, form);
  copyDecisionTiming(lead, form);
  return form;
}
