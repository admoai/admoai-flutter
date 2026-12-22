/// Lead Generation (interactive experience) opt-in, request extension and the
/// per-creative descriptor.
///
/// The wire names of [StandardAttributeKey] are the contract pack's
/// `standard-fields.json` `prefillKeys`, in the same order.
library;

import '../interactive/bridge_protocol.dart' show BridgeContract;
import '../utils/boot_clock.dart';
import 'form_experience.dart' show FormExperienceType;

/// A standard attribute an app may be able to fill into a Lead Generation form.
enum StandardAttributeKey {
  firstName('firstName'),
  lastName('lastName'),
  fullName('fullName'),
  email('email'),
  phone('phone'),
  age('age'),
  gender('gender');

  /// The exact catalog key sent and received on the wire.
  final String wireName;

  const StandardAttributeKey(this.wireName);

  /// Exact match on [wireName]; unknown or `null` is `null`. Never throws.
  static StandardAttributeKey? fromWire(String? value) {
    if (value == null) return null;
    for (final key in values) {
      if (key.wireName == value) return key;
    }
    return null;
  }
}

/// Supplies the standard attributes the app could fill into a Lead Generation
/// form, and their values once the viewer opened one. An app with no prefill
/// returns an empty set and an empty map.
abstract interface class LeadFormValueProvider {
  /// The keys the app could fill for the current user. Answer from memory,
  /// without reading or fetching any value: it is read each time a decision
  /// request is built, and only key names leave the device with the request.
  Set<StandardAttributeKey> get availableKeys;

  /// Called only after the viewer opened a form and it activated, only with the
  /// [keys] that form requests, for the signed-in user. Return what you already
  /// hold for the current user (a key you do not hold is simply absent); never
  /// fetch from a server for this. An answer that takes longer than the shared
  /// contract allows, one that throws, or one that arrives after the form was
  /// disposed or the user changed is ignored. The values are the user's
  /// personal data: the SDK never logs them and never keeps them past the
  /// prefill message.
  Future<Map<StandardAttributeKey, String>> lookUpValues(
      Set<StandardAttributeKey> keys);
}

/// The `interactiveExperience` object of a decision request.
class InteractiveExperienceCapability {
  /// Always `true` when constructed by the SDK.
  final bool supported;

  /// Deduplicated, in [StandardAttributeKey] declaration order.
  final List<StandardAttributeKey> availableAttributeKeys;

  /// The experience types the app shows: the forms in [FormExperienceType.known]
  /// order, then [FormExperienceType.saveToWallet]; or `null` when the app declared Lead Generation alone: the field is then
  /// omitted and the engine reads lead forms only, as before the field existed.
  final List<FormExperienceType>? supportedTypes;

  InteractiveExperienceCapability({
    required Iterable<StandardAttributeKey> availableAttributeKeys,
    Iterable<FormExperienceType>? supportedTypes,
  })  : supported = true,
        availableAttributeKeys = List.unmodifiable(
          StandardAttributeKey.values
              .where(availableAttributeKeys.toSet().contains),
        ),
        supportedTypes = supportedTypes == null
            ? null
            : List.unmodifiable(
                const [
                  ...FormExperienceType.known,
                  FormExperienceType.saveToWallet,
                ].where(supportedTypes.toSet().contains),
              );

  Map<String, dynamic> toJson() => {
        'supported': supported,
        'availableAttributeKeys': [
          for (final key in availableAttributeKeys) key.wireName,
        ],
        if (supportedTypes != null)
          'supportedTypes': [
            for (final type in supportedTypes!) type.wireName,
          ],
      };
}

/// The interactive experience a creative carries. `null` on a creative means an
/// ordinary creative; see [tryFromJson].
sealed class InteractiveExperience {
  const InteractiveExperience();

  String? get type;

  /// Never throws. `null` input is `null` (absent); anything this SDK cannot
  /// open is an [UnsupportedInteractiveExperience].
  static InteractiveExperience? tryFromJson(dynamic raw) {
    if (raw == null) return null;
    if (raw is! Map) return const UnsupportedInteractiveExperience(type: null);
    final type = raw['type'];
    if (type is! String) {
      return const UnsupportedInteractiveExperience(type: null);
    }
    if (type != LeadGenerationExperience.wireType) {
      return UnsupportedInteractiveExperience(type: type);
    }
    return LeadGenerationExperience._tryFromJson(raw) ??
        UnsupportedInteractiveExperience(type: type);
  }
}

/// A Lead Generation form the app may open for this creative.
final class LeadGenerationExperience extends InteractiveExperience {
  static const String wireType = 'lead_generation';

  final String formId;
  final String preparedVersionId;
  final String formInstanceId;
  final Uri _launchUrl;
  final String _preparationToken;

  /// UTC.
  final DateTime expiresAt;

  /// Keys this form asks to prefill, in server order, known keys only.
  final List<StandardAttributeKey> prefillAttributeKeys;

  const LeadGenerationExperience({
    required this.formId,
    required this.preparedVersionId,
    required this.formInstanceId,
    required Uri launchUrl,
    required String preparationToken,
    required this.expiresAt,
    this.prefillAttributeKeys = const <StandardAttributeKey>[],
  })  : _launchUrl = launchUrl,
        _preparationToken = preparationToken;

  @override
  String get type => wireType;

  static String? _nonBlank(dynamic v) =>
      v is String && v.trim().isNotEmpty ? v : null;

  static LeadGenerationExperience? _tryFromJson(Map raw) {
    final formId = _nonBlank(raw['formId']);
    final preparedVersionId = _nonBlank(raw['preparedVersionId']);
    final formInstanceId = _nonBlank(raw['formInstanceId']);
    final token = _nonBlank(raw['preparationToken']);
    final rawUrl = raw['launchUrl'];
    final rawExpiry = raw['expiresAt'];
    final launchUrl = rawUrl is String ? Uri.tryParse(rawUrl) : null;
    final expiresAt = rawExpiry is String ? DateTime.tryParse(rawExpiry) : null;
    final rawKeys = raw['prefillAttributeKeys'];
    if (formId == null ||
        preparedVersionId == null ||
        formInstanceId == null ||
        // The bridge identity the form must carry: an id off the contract's
        // shape could never open, so the creative is not openable.
        !BridgeContract.shipped.instanceIdPattern.hasMatch(formInstanceId) ||
        token == null ||
        launchUrl == null ||
        launchUrl.scheme != 'https' ||
        launchUrl.host.isEmpty ||
        expiresAt == null ||
        (rawKeys != null && rawKeys is! List)) {
      return null;
    }
    final keys = <StandardAttributeKey>[];
    for (final entry in (rawKeys as List? ?? const [])) {
      final key = entry is String ? StandardAttributeKey.fromWire(entry) : null;
      if (key != null && !keys.contains(key)) keys.add(key);
    }
    return LeadGenerationExperience(
      formId: formId,
      preparedVersionId: preparedVersionId,
      formInstanceId: formInstanceId,
      launchUrl: launchUrl,
      preparationToken: token,
      expiresAt: expiresAt.toUtc(),
      prefillAttributeKeys: List.unmodifiable(keys),
    );
  }

  @override
  String toString() => 'LeadGenerationExperience(formId: $formId, '
      'formInstanceId: $formInstanceId, '
      'expiresAt: ${expiresAt.toIso8601String()})';
}

/// SDK-internal: how [experience]'s expiry is judged without trusting the
/// device's wall clock, from the decision response that carried it.
typedef LeadGenerationDeadline = ({
  /// When it expires on the boot clock ([leadGenerationMonotonicNow]); null
  /// when that clock could not be read at receipt.
  Duration? monotonic,

  /// Server time minus device time when the response arrived.
  Duration serverOffset,
});

final Expando<LeadGenerationDeadline> _deadlines =
    Expando<LeadGenerationDeadline>();

/// SDK-internal: elapsed time on a clock that the device's wall clock cannot
/// move and that keeps counting while the device sleeps ([bootClockNow]), or
/// null when it cannot be read.
Duration? leadGenerationMonotonicNow() => bootClockNow();

/// SDK-internal: records the server's view of [experience]'s time left, taken
/// from the decision response's `Date` ([serverDate]), when the response was
/// received ([deviceNow] on the device clock, [receivedAt] on the monotonic
/// one). The form then expires when either clock says so: the monotonic one
/// (a device clock set back cannot keep it alive) or the device clock corrected
/// by the server offset (which keeps counting while the device sleeps).
void stampLeadGenerationDeadline(LeadGenerationExperience experience,
        {required DateTime serverDate,
        required DateTime deviceNow,
        required Duration? receivedAt}) =>
    stampFormDeadline(experience, experience.expiresAt,
        serverDate: serverDate, deviceNow: deviceNow, receivedAt: receivedAt);

/// SDK-internal: [stampLeadGenerationDeadline] for any descriptor ([carrier])
/// that expires at [expiresAt], such as a `FormExperience`.
void stampFormDeadline(Object carrier, DateTime expiresAt,
    {required DateTime serverDate,
    required DateTime deviceNow,
    required Duration? receivedAt}) {
  _deadlines[carrier] = (
    monotonic: receivedAt == null
        ? null
        : receivedAt + expiresAt.difference(serverDate.toUtc()),
    serverOffset: serverDate.toUtc().difference(deviceNow.toUtc()),
  );
}

/// SDK-internal: the stamped deadline of [experience], or null (judge
/// [LeadGenerationExperience.expiresAt] against the device clock alone).
LeadGenerationDeadline? leadGenerationDeadline(
        LeadGenerationExperience experience) =>
    _deadlines[experience];

/// SDK-internal: the deadline stamped on [carrier], or null.
LeadGenerationDeadline? formDeadline(Object carrier) => _deadlines[carrier];

/// SDK-internal: puts the deadline stamped on [from] on [to] as well.
void copyFormDeadline(Object from, Object to) {
  final stamp = _deadlines[from];
  if (stamp != null) _deadlines[to] = stamp;
}

/// SDK-internal: the launch URL and preparation token of [experience]. Not part
/// of the public API (hidden from the package export).
({Uri launchUrl, String preparationToken}) leadGenerationLaunch(
        LeadGenerationExperience experience) =>
    (
      launchUrl: experience._launchUrl,
      preparationToken: experience._preparationToken,
    );

/// An experience this SDK cannot open: an unknown `type`, or a `lead_generation`
/// descriptor that is malformed. The app must treat the creative as not
/// openable: no dead click, no guessed URL.
final class UnsupportedInteractiveExperience extends InteractiveExperience {
  @override
  final String? type;

  const UnsupportedInteractiveExperience({required this.type});

  @override
  String toString() => 'UnsupportedInteractiveExperience(type: $type)';
}
