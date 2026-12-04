import 'dart:convert';

import 'decision_request.dart' show JourneyOpt;
import 'interactive_experience.dart';

typedef DecisionResponse = List<Decision>;

/// Tolerant Reader helpers: extract a value only when it has the expected
/// type, returning `null` otherwise. These never throw on missing, extra, or
/// retyped fields (docs.admoai.com Tolerant Reader policy).
String? _asString(dynamic v) => v is String ? v : null;
bool? _asBool(dynamic v) => v is bool ? v : null;
int? _asInt(dynamic v) => v is int ? v : (v is num ? v.toInt() : null);
double? _asDouble(dynamic v) => v is num ? v.toDouble() : null;
Map<String, dynamic>? _asMap(dynamic v) => v is Map<String, dynamic> ? v : null;

/// An integer as JSON writes it: `1`, or `1.0` (Dart decodes the latter as a double). A
/// fractional number or any other type is `null`, never truncated.
int? _asWholeNumber(dynamic v) {
  if (v is int) return v;
  if (v is double && v.isFinite && v == v.truncateToDouble()) return v.toInt();
  return null;
}

class Decision {
  final String placement;
  final List<Creative>? creatives;

  Decision({
    required this.placement,
    this.creatives,
  });

  factory Decision.fromJson(Map<String, dynamic> json) {
    final rawCreatives = json['creatives'];
    return Decision(
      // Tolerant: default to '' rather than throw when placement is
      // missing/retyped (a decision with no placement key is still a valid
      // no-ad shape to a caller).
      placement: _asString(json['placement']) ?? '',
      // Tolerant: only iterate a real list, and skip entries that are not
      // objects. Creative.fromJson is itself total (never throws).
      creatives: rawCreatives is List
          ? rawCreatives
              .map(_asMap)
              .whereType<Map<String, dynamic>>()
              .map(Creative.fromJson)
              .toList()
          : null,
    );
  }
}

extension DecisionNoAd on Decision {
  /// Whether this decision carries a renderable creative. `false` covers both
  /// no-ad shapes the engine emits — `creatives: []` (e.g. single-brand
  /// takeover protection) and `creatives: null` (ordinary no-fill).
  ///
  /// The SDK treats both uniformly as "no ad": render nothing, fire no
  /// tracking, and never substitute a local, cached, or competing ad. The two
  /// shapes are not a stable "protected takeover" signal (the reason is
  /// server-side only), so do not branch on which empty shape was returned.
  bool get hasCreative => creatives != null && creatives!.isNotEmpty;

  /// Inverse of [hasCreative] — a clean no-ad state.
  bool get isNoAd => !hasCreative;
}

class Creative {
  final List<Content> contents;
  final Metadata? metadata;
  final Advertiser advertiser;

  /// Template info, or `null` when the block is absent or malformed.
  ///
  /// Was non-nullable and defaulted to `Template(key: '')`, so a publisher checking
  /// `creative.template == null` — the natural guard, and the one that works on iOS and Android —
  /// never saw null and instead rendered against an empty key. Nullable here matches both.
  final Template? template;

  final Tracking tracking;
  final String? delivery;
  final VastData? vast;
  final List<VerificationScriptResource>? verificationScriptResources;

  /// Read-only Journey metadata, present only for Journey-served creatives
  /// (`null` for normal Ads). The SDK preserves it verbatim and must not use
  /// it to infer stage progression, completion, or billing.
  final CreativeJourney? journey;

  /// A Carousel's slides, in the order the server sent them (never re-sorted by
  /// [Slide.position]). Empty for every creative that is not a Carousel.
  ///
  /// Each slide carries its own contents and its own trackers, and they stay attached to the
  /// slide: a slide view or click is reported with that slide's [SlideTracking], not with the
  /// creative's. The creative-level [tracking] of a Carousel has no click.
  ///
  /// **Rendering the slides is your job.** The SDK draws no carousel and knows nothing about
  /// paging, scroll position or which slide is on screen.
  final List<Slide> slides;

  /// The interactive experience (Lead Generation) this creative carries, or
  /// `null` for an ordinary creative. Per creative: one response can mix both.
  final InteractiveExperience? interactiveExperience;

  Creative({
    required this.contents,
    this.metadata,
    required this.advertiser,
    this.template,
    required this.tracking,
    this.delivery,
    this.vast,
    this.verificationScriptResources,
    this.journey,
    this.slides = const <Slide>[],
    this.interactiveExperience,
  });

  /// Tolerant Reader parse: never throws. Missing/retyped required blocks fall
  /// back to safe defaults (empty contents, empty Advertiser/Template, empty
  /// Tracking) and malformed list entries are dropped, so one bad field cannot
  /// drop the whole response. Values the SDK does not recognize are ignored.
  factory Creative.fromJson(Map<String, dynamic> json) {
    final rawContents = json['contents'];
    final rawVerifications = json['verificationScriptResources'];
    return Creative(
      contents: rawContents is List
          ? rawContents.map(Content.tryFromJson).whereType<Content>().toList()
          : <Content>[],
      metadata: _asMap(json['metadata']) == null
          ? null
          : Metadata.fromJson(_asMap(json['metadata'])!),
      advertiser: _asMap(json['advertiser']) == null
          ? Advertiser()
          : Advertiser.fromJson(_asMap(json['advertiser'])!),
      template: _asMap(json['template']) == null
          ? null
          : Template.fromJson(_asMap(json['template'])!),
      tracking: _asMap(json['tracking']) == null
          ? Tracking()
          : Tracking.fromJson(_asMap(json['tracking'])!),
      delivery: _asString(json['delivery']),
      vast: _asMap(json['vast']) == null
          ? null
          : VastData.fromJson(_asMap(json['vast'])!),
      verificationScriptResources: rawVerifications is List
          ? rawVerifications
              .map(VerificationScriptResource.tryFromJson)
              .whereType<VerificationScriptResource>()
              .toList()
          : null,
      journey: _asMap(json['journey']) == null
          ? null
          : CreativeJourney.fromJson(_asMap(json['journey'])!),
      slides: _slidesFrom(rawContents),
      interactiveExperience:
          InteractiveExperience.tryFromJson(json['interactiveExperience']),
    );
  }

  /// Straight off the wire, like [CreativeMatchedPoints.matchedPoints]: server order kept
  /// (never sorted by `position`). A slide that lacks a usable id or position is dropped on its
  /// own, and a malformed entry inside a slide is dropped on its own; neither can fail the
  /// creative. The `slides` entry also stays in [contents], exactly as before.
  static List<Slide> _slidesFrom(dynamic rawContents) {
    if (rawContents is! List) return const <Slide>[];
    for (final entry in rawContents) {
      final map = _asMap(entry);
      if (map == null || map['key'] != slidesContentKey) continue;
      final raw = map['value'];
      if (raw is! List) return const <Slide>[];
      return raw.map(Slide.tryFromJson).whereType<Slide>().toList();
    }
    return const <Slide>[];
  }
}

/// The `contents` key the engine puts a Carousel's slides under.
const String slidesContentKey = 'slides';

/// One slide of a Carousel creative. See [Creative.slides].
class Slide {
  /// The slide's public id (`slide_<ULID>`), stable across requests.
  final String slideId;

  /// The slide's 1-based position as the server numbered it. Informational: the order of
  /// [Creative.slides] is the order to render.
  final int position;

  final List<Content> contents;

  /// This slide's own beacons. Absent leaves the slide perfectly renderable.
  final SlideTracking? tracking;

  Slide({
    required this.slideId,
    required this.position,
    required this.contents,
    this.tracking,
  });

  /// Tolerant Reader variant: returns `null` when the entry is not an object or lacks a usable
  /// `slideId` or `position`. Those two are structurally required: a slide without them cannot
  /// be told apart or ordered by a publisher, so the list level drops it. Everything inside a
  /// slide is tolerant: contents drop malformed entries, a malformed `tracking` becomes `null`.
  static Slide? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    final slideId = _asString(map['slideId']);
    final position = _asWholeNumber(map['position']);
    if (slideId == null || position == null) return null;
    final rawContents = map['contents'];
    return Slide(
      slideId: slideId,
      position: position,
      contents: rawContents is List
          ? rawContents.map(Content.tryFromJson).whereType<Content>().toList()
          : <Content>[],
      tracking: SlideTracking.tryFromJson(map['tracking']),
    );
  }
}

/// One slide's beacon lists: the slide view and the slide click.
class SlideTracking {
  final List<TrackingItem>? views;
  final List<TrackingItem>? clicks;

  SlideTracking({this.views, this.clicks});

  /// Tolerant Reader variant: `null` when the block is not an object; a list that is missing
  /// or not a list is `null`, and a malformed entry inside one is dropped on its own.
  static SlideTracking? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    return SlideTracking(
      views: MatchedPointTracking._list(map['views']),
      clicks: MatchedPointTracking._list(map['clicks']),
    );
  }
}

/// Read-only Journey Takeover Ads metadata attached to a Journey-served
/// [Creative] under the response key `journey`. Field names match the
/// decision-engine v20251101 `CreativeJourney` contract exactly.
///
/// Every field is nullable and parsed defensively (Tolerant Reader policy):
/// unknown/missing/retyped fields degrade to `null` and never throw, so older
/// and newer SDK builds survive additive engine evolution without a version
/// bump. All values are server-owned and read-only.
class CreativeJourney {
  final String? dealId;
  final String? instanceId;
  final String? definitionKey;
  final String? stageId;
  final String? stageKey;
  final String? stageNodeId;
  final String? sessionId;

  /// Effective opt status echoed by the engine. Parsed as an open set:
  /// unknown/absent values are `null` (malformed/unknown — not a business
  /// state; valid engine values are `in`/`out`).
  final JourneyOpt? optStatus;

  /// True only on the serve that completes a `final_stage` Journey. For
  /// `custom_event` deals this is `false` and completion is signalled via
  /// `tracking.completions` instead.
  final bool? isCompletion;

  /// Open-set strings (kept raw to tolerate future engine values).
  final String? pricingModel;
  final String? fallbackBillingMode;

  CreativeJourney({
    this.dealId,
    this.instanceId,
    this.definitionKey,
    this.stageId,
    this.stageKey,
    this.stageNodeId,
    this.sessionId,
    this.optStatus,
    this.isCompletion,
    this.pricingModel,
    this.fallbackBillingMode,
  });

  factory CreativeJourney.fromJson(Map<String, dynamic> json) {
    return CreativeJourney(
      dealId: _asString(json['dealId']),
      instanceId: _asString(json['instanceId']),
      definitionKey: _asString(json['definitionKey']),
      stageId: _asString(json['stageId']),
      stageKey: _asString(json['stageKey']),
      stageNodeId: _asString(json['stageNodeId']),
      sessionId: _asString(json['sessionId']),
      optStatus: JourneyOpt.fromWire(_asString(json['optStatus'])),
      isCompletion: _asBool(json['isCompletion']),
      pricingModel: _asString(json['pricingModel']),
      fallbackBillingMode: _asString(json['fallbackBillingMode']),
    );
  }
}

class VerificationScriptResource {
  final String vendorKey;
  final String scriptUrl;
  final String? verificationParameters;

  VerificationScriptResource({
    required this.vendorKey,
    required this.scriptUrl,
    this.verificationParameters,
  });

  factory VerificationScriptResource.fromJson(Map<String, dynamic> json) {
    return VerificationScriptResource(
      vendorKey: _asString(json['vendorKey']) ?? '',
      scriptUrl: _asString(json['scriptUrl']) ?? '',
      verificationParameters: _asString(json['verificationParameters']),
    );
  }

  /// Tolerant Reader variant: returns `null` (instead of throwing or yielding a
  /// useless entry) when the item is not an object or lacks a usable
  /// `vendorKey`/`scriptUrl`. Used by [Creative.fromJson] to drop malformed
  /// verification entries without failing the whole parse.
  static VerificationScriptResource? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    final vendorKey = _asString(map['vendorKey']);
    final scriptUrl = _asString(map['scriptUrl']);
    if (vendorKey == null || scriptUrl == null) return null;
    return VerificationScriptResource(
      vendorKey: vendorKey,
      scriptUrl: scriptUrl,
      verificationParameters:
          _verificationParameters(map['verificationParameters']),
    );
  }
}

/// Reads `verificationParameters`, which the engine types as `any`.
///
/// A plain string passes through verbatim; an object or array is encoded to compact JSON text so
/// the vendor payload survives. It previously went through a string-only cast, so anything
/// structured became `null` — the resource still decoded and looked usable while the parameters
/// IAS or DoubleVerify need to attribute a measurement were silently gone. Android already
/// preserved these; this brings Flutter in line.
///
/// An explicit null stays `null` on purpose: it carries no payload, and encoding it to the literal
/// string `"null"` would hand the vendor a fake value.
String? _verificationParameters(dynamic raw) {
  if (raw == null) return null;
  if (raw is String) return raw;
  try {
    return jsonEncode(raw);
  } catch (_) {
    return null;
  }
}

class Content {
  final String key;
  final dynamic value;
  final String type;

  Content({
    required this.key,
    required this.value,
    required this.type,
  });

  factory Content.fromJson(Map<String, dynamic> json) {
    return Content(
      key: _asString(json['key']) ?? '',
      value: json['value'],
      type: _asString(json['type']) ?? '',
    );
  }

  /// Tolerant Reader variant: returns `null` when the entry is not an object or
  /// has no usable `key`/`type`. Used by [Creative.fromJson] to drop malformed
  /// content entries rather than throw. (`value` is passed through as-is.)
  static Content? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    final key = _asString(map['key']);
    final type = _asString(map['type']);
    if (key == null || type == null) return null;
    return Content(key: key, value: map['value'], type: type);
  }
}

extension ContentListExtension on List<Content> {
  Content? getContent(String key) => where((c) => c.key == key).firstOrNull;

  bool hasContents() => isNotEmpty;

  bool isType(String key, String type) =>
      any((c) => c.key == key && c.type == type);
}

/// Ad priority as returned by the engine.
///
/// Was a raw `String` here while iOS and Android both expose a typed enum, so branching on
/// priority meant hardcoding string literals on Flutter only. Unknown future tiers decode to
/// [unknown] rather than throwing, matching both.
enum Priority {
  sponsorship('sponsorship'),
  standard('standard'),
  house('house'),
  unknown('unknown');

  final String value;
  const Priority(this.value);

  /// Tolerant parse: an unrecognised, absent or retyped value yields [unknown].
  static Priority fromWire(String? raw) {
    for (final p in Priority.values) {
      if (p.value == raw) return p;
    }
    return Priority.unknown;
  }
}

class Metadata {
  final String adId;
  final String creativeId;
  final String? advertiserId;
  final String templateId;
  final String placementId;

  /// Render-level attribution key the engine mints per served creative
  /// (`impId`). Present on Journey serves, `null` for normal ads.
  ///
  /// Read-only passthrough of the engine contract, for reconciling a specific
  /// render against reporting. The encrypted tracking token remains the
  /// authoritative source server-side — this is not a substitute for it, and the
  /// SDK never derives anything from it.
  final String? impId;

  final Priority priority;
  final String? language;
  final int? duration;
  final String? aspectRatio;
  final bool? isSkippable;

  /// Seconds before a skippable video may be skipped (`skipOffsetSeconds`).
  final int? skipOffsetSeconds;

  /// End-card presentation mode for video creatives (`endCardMode`). Kept as a
  /// raw open-set string to tolerate future engine values.
  final String? endCardMode;

  final String? format;
  final String? style;

  /// The standard native format this creative is served as (`card`, `carousel`,
  /// `expandable_banner`, `branded_assets`, `standard_video`, `sponsored_pin_location`).
  /// Absent when the engine does not send it, never an empty string. Open-set: keep an
  /// unknown value verbatim.
  final String? effectiveStandardFormatKey;

  /// The version of that standard format. Absent when not sent or not a whole number (a
  /// fractional value is not a version, so it is `null`, never truncated).
  final int? effectiveStandardFormatVersion;

  /// Where the creative's template comes from: `admoai_standard` (the standard itself) or
  /// `based_on_standard` (an operator's template built on it). Open-set: an unknown value is
  /// kept verbatim, and absent is `null`.
  final String? templateSource;

  /// What the creative's asset is for, when its standard format names one (Branded Assets:
  /// `vehicle_marker`). Open-set: an unknown value is kept verbatim. Absent when the engine does
  /// not send it (every other format), never an empty string.
  final String? assetContext;

  Metadata({
    required this.adId,
    required this.creativeId,
    this.advertiserId,
    required this.templateId,
    required this.placementId,
    this.impId,
    required this.priority,
    this.language,
    this.duration,
    this.aspectRatio,
    this.isSkippable,
    this.skipOffsetSeconds,
    this.endCardMode,
    this.format,
    this.style,
    this.effectiveStandardFormatKey,
    this.effectiveStandardFormatVersion,
    this.templateSource,
    this.assetContext,
  });

  /// Tolerant Reader parse: never throws. Currently-required id fields default
  /// to `''` when missing/retyped (preserving the non-null public API rather
  /// than a source-breaking widening to nullable); optional fields degrade to
  /// `null`.
  factory Metadata.fromJson(Map<String, dynamic> json) {
    return Metadata(
      adId: _asString(json['adId']) ?? '',
      creativeId: _asString(json['creativeId']) ?? '',
      advertiserId: _asString(json['advertiserId']),
      templateId: _asString(json['templateId']) ?? '',
      placementId: _asString(json['placementId']) ?? '',
      impId: _asString(json['impId']),
      priority: Priority.fromWire(_asString(json['priority'])),
      language: _asString(json['language']),
      duration: _asInt(json['duration']),
      aspectRatio: _asString(json['aspectRatio']),
      isSkippable: _asBool(json['isSkippable']),
      skipOffsetSeconds: _asInt(json['skipOffsetSeconds']),
      endCardMode: _asString(json['endCardMode']),
      format: _asString(json['format']),
      style: _asString(json['style']),
      // Open-set strings, absent when the engine does not send them (it omits all three while
      // the standard formats are off). A wrong type is `null`, never a throw.
      effectiveStandardFormatKey: _asString(json['effectiveStandardFormatKey']),
      effectiveStandardFormatVersion:
          _asWholeNumber(json['effectiveStandardFormatVersion']),
      templateSource: _asString(json['templateSource']),
      assetContext: _asString(json['assetContext']),
    );
  }
}

class Advertiser {
  final String? id;
  final String? name;
  final String? legalName;
  final String? logoUrl;

  Advertiser({
    this.id,
    this.name,
    this.legalName,
    this.logoUrl,
  });

  factory Advertiser.fromJson(Map<String, dynamic> json) {
    return Advertiser(
      id: _asString(json['id']),
      name: _asString(json['name']),
      legalName: _asString(json['legalName']),
      logoUrl: _asString(json['logoUrl']),
    );
  }
}

class Template {
  final String key;
  final String? style;

  Template({
    required this.key,
    this.style,
  });

  factory Template.fromJson(Map<String, dynamic> json) {
    return Template(
      key: _asString(json['key']) ?? '',
      style: _asString(json['style']),
    );
  }
}

class Tracking {
  final List<TrackingItem>? impressions;
  final List<TrackingItem>? clicks;
  final List<TrackingItem>? custom;
  final List<TrackingItem>? videoEvents;

  /// Journey completion tracking URLs. Populated only for Journey deals using
  /// `completion_strategy = 'custom_event'`; the SDK fires the matching entry
  /// once when the publisher-mapped completion action occurs. Empty/absent for
  /// `final_stage` deals (completion is recorded server-side) and normal Ads.
  final List<TrackingItem>? completions;

  /// Third-party event trackers (agency ad servers such as CM360), served
  /// additively under `X-Decision-Version: 2025-11-01` and absent otherwise
  /// (the engine never sends `[]`). [AdMoai.fireImpression]/[AdMoai.fireClick]
  /// fan these out automatically through a credential-isolated dispatcher —
  /// publishers never fire them by hand. Not addressed by key, so deliberately
  /// outside [TrackingType]/[getTrackingUrl]: entries are matched by event
  /// semantics (`eventType`/`matchType`/`eventKey`).
  final List<ThirdPartyTracker>? thirdPartyTrackers;

  Tracking({
    this.impressions,
    this.clicks,
    this.custom,
    this.videoEvents,
    this.completions,
    this.thirdPartyTrackers,
  });

  factory Tracking.fromJson(Map<String, dynamic> json) {
    return Tracking(
      impressions: _trackingList(json['impressions']),
      clicks: _trackingList(json['clicks']),
      custom: _trackingList(json['custom']),
      videoEvents: _trackingList(json['videoEvents']),
      completions: _trackingList(json['completions']),
      thirdPartyTrackers: _thirdPartyTrackerList(json['thirdPartyTrackers']),
    );
  }

  /// Tolerant Reader list parse for [ThirdPartyTracker] entries: `null` when
  /// the value is not a list; individual malformed entries are dropped.
  static List<ThirdPartyTracker>? _thirdPartyTrackerList(dynamic value) {
    if (value is! List) return null;
    return value
        .map(ThirdPartyTracker.tryFromJson)
        .whereType<ThirdPartyTracker>()
        .toList();
  }

  /// Tolerant Reader list parse: returns `null` when the value is not a list,
  /// and silently drops individual entries that are missing/retyped `key`/`url`
  /// rather than throwing. Keeps a malformed entry from breaking the whole
  /// response — important for `completions` (new Journey code) and consistent
  /// across all tracking categories.
  static List<TrackingItem>? _trackingList(dynamic value) {
    if (value is! List) return null;
    return value
        .map(TrackingItem.tryFromJson)
        .whereType<TrackingItem>()
        .toList();
  }

  bool hasTrackingFor(TrackingType type, String key) {
    switch (type) {
      case TrackingType.impression:
        return impressions?.any((item) => item.key == key) ?? false;
      case TrackingType.click:
        return clicks?.any((item) => item.key == key) ?? false;
      case TrackingType.custom:
        return custom?.any((item) => item.key == key) ?? false;
      case TrackingType.videoEvent:
        return videoEvents?.any((item) => item.key == key) ?? false;
      case TrackingType.completion:
        return completions?.any((item) => item.key == key) ?? false;
    }
  }

  String? getTrackingUrl(TrackingType type, String key) {
    switch (type) {
      case TrackingType.impression:
        return getImpressionUrl(key: key);
      case TrackingType.click:
        return getClickUrl(key: key);
      case TrackingType.custom:
        return getCustomUrl(key: key);
      case TrackingType.videoEvent:
        return getVideoEventUrl(key: key);
      case TrackingType.completion:
        return getCompletionUrl(key: key);
    }
  }

  String? getImpressionUrl({String key = 'default'}) {
    return impressions?.where((item) => item.key == key).firstOrNull?.url;
  }

  String? getClickUrl({String key = 'default'}) {
    return clicks?.where((item) => item.key == key).firstOrNull?.url;
  }

  String? getCustomUrl({required String key}) {
    return custom?.where((item) => item.key == key).firstOrNull?.url;
  }

  String? getVideoEventUrl({required String key}) {
    return videoEvents?.where((item) => item.key == key).firstOrNull?.url;
  }

  String? getCompletionUrl({required String key}) {
    return completions?.where((item) => item.key == key).firstOrNull?.url;
  }
}

/// The `contents` key the engine puts Matched Points under.
const String matchedPointsContentKey = 'matched_points';

/// One Matched Point's three beacon lists.
///
/// `views` and `taps` are analytics only and cost nothing. `clicks` is a standard billable click
/// at the campaign's CPC, attributed to that location — which is why `trackPointClick` replaces
/// the creative-level click rather than joining it.
class MatchedPointTracking {
  final List<TrackingItem>? views;
  final List<TrackingItem>? taps;
  final List<TrackingItem>? clicks;

  MatchedPointTracking({this.views, this.taps, this.clicks});

  static List<TrackingItem>? _list(dynamic raw) {
    if (raw is! List) return null;
    return raw
        .map((e) {
          final map = _asMap(e);
          if (map == null) return null;
          final key = _asString(map['key']);
          final url = _asString(map['url']);
          if (key == null || url == null) return null;
          return TrackingItem(key: key, url: url);
        })
        .whereType<TrackingItem>()
        .toList();
  }

  static MatchedPointTracking? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    return MatchedPointTracking(
      views: _list(map['views']),
      taps: _list(map['taps']),
      clicks: _list(map['clicks']),
    );
  }
}

/// One Advertiser Location a Sponsored Pin creative is promoting.
///
/// Read [clickUrl] verbatim. The engine has already applied the precedence — the location's own
/// URL, unless the campaign overrides every pin with the creative's default — so falling back to
/// the creative's URL would silently defeat a campaign that deliberately points each shop at its
/// own page.
class MatchedPoint {
  /// The Advertiser Location's public id. The server's internal integer never leaves it.
  final String id;
  final String name;

  /// Absent when the location has no address — never an empty string.
  final String? address;
  final double latitude;
  final double longitude;

  /// Metres from the point the request searched around.
  final int distance;

  /// Where a click on this pin goes, already resolved. Absent when nothing supplies one: a pin
  /// with no destination is still a pin on the map.
  final String? clickUrl;

  /// This point's own beacons. Absent leaves the point perfectly renderable — it simply has
  /// nothing to report.
  final MatchedPointTracking? tracking;

  MatchedPoint({
    required this.id,
    required this.name,
    this.address,
    required this.latitude,
    required this.longitude,
    required this.distance,
    this.clickUrl,
    this.tracking,
  });

  /// Tolerant Reader variant: returns `null` when the entry is not an object or is missing a
  /// field the point cannot be rendered without, so one malformed point never costs the others.
  static MatchedPoint? tryFromJson(dynamic json) {
    final map = _asMap(json);
    if (map == null) return null;
    final id = _asString(map['id']);
    final name = _asString(map['name']);
    final latitude = _asDouble(map['latitude']);
    final longitude = _asDouble(map['longitude']);
    final distance = _asInt(map['distance']);
    if (id == null ||
        name == null ||
        latitude == null ||
        longitude == null ||
        distance == null) {
      return null;
    }
    return MatchedPoint(
      id: id,
      name: name,
      address: _asString(map['address']),
      latitude: latitude,
      longitude: longitude,
      distance: distance,
      clickUrl: _asString(map['clickUrl']),
      tracking: MatchedPointTracking.tryFromJson(map['tracking']),
    );
  }
}

/// The Advertiser Locations this creative is promoting, nearest first (Sponsored Pin Locations,
/// epic #3138). Empty for every creative that is not a Sponsored Pin creative.
///
/// Resolved from the `matched_points` entry in [Creative.contents], where the wire format puts
/// it — mirroring it onto the creative as well would give two places to read the same thing and
/// one of them to forget. Tolerant per entry: a malformed point is dropped and its siblings
/// survive.
///
/// **Rendering these is your job.** The SDK draws no map and knows nothing about clustering,
/// sheets or scroll position, which is exactly why it never fires a point event on your behalf.
///
/// The points are read once per creative and the same [MatchedPoint] objects are returned on every
/// call (in a new list each time), so the SDK's internal bookkeeping about an answer stays
/// attached to the points the app holds.
extension CreativeMatchedPoints on Creative {
  List<MatchedPoint> get matchedPoints {
    for (final content in contents) {
      if (content.key != matchedPointsContentKey) continue;
      final raw = content.value;
      if (raw is! List) return const <MatchedPoint>[];
      final cached = _readPoints[this];
      if (cached != null && identical(cached.raw, raw)) {
        return List<MatchedPoint>.of(cached.points);
      }
      final points =
          raw.map(MatchedPoint.tryFromJson).whereType<MatchedPoint>().toList();
      _readPoints[this] = (raw: raw, points: points);
      return List<MatchedPoint>.of(points);
    }
    return const <MatchedPoint>[];
  }
}

/// The points last read from a creative, with the raw list they were read from, so a changed
/// `contents` is read again.
final Expando<({List<dynamic> raw, List<MatchedPoint> points})> _readPoints =
    Expando<({List<dynamic> raw, List<MatchedPoint> points})>('matchedPoints');

class TrackingItem {
  final String key;
  final String url;

  TrackingItem({
    required this.key,
    required this.url,
  });

  factory TrackingItem.fromJson(Map<String, dynamic> json) {
    return TrackingItem(
      key: json['key'] as String,
      url: json['url'] as String,
    );
  }

  /// Tolerant Reader variant: returns `null` (instead of throwing) when the
  /// entry is not a map or is missing/retyped `key`/`url`. Used by
  /// [Tracking._trackingList] so one malformed entry cannot break the whole
  /// response parse.
  static TrackingItem? tryFromJson(dynamic json) {
    if (json is! Map) return null;
    final key = json['key'];
    final url = json['url'];
    if (key is! String || url is! String) return null;
    return TrackingItem(key: key, url: url);
  }
}

/// One fixed third-party tracker entry, exactly as the engine serialized it
/// (`tracking.thirdPartyTrackers[]`, served additively under
/// `X-Decision-Version: 2025-11-01`).
///
/// Fields stay raw [String]s so decoding is tolerant of values this SDK
/// version does not know; semantic validation (event/match shape, HTTPS)
/// happens at fire time in `ThirdPartyTrackerDispatcher`, where invalid
/// entries are dropped individually with a sanitized log. The [url] is stored
/// and dispatched verbatim — never normalized, re-encoded, or logged.
class ThirdPartyTracker {
  /// Public tracker id (`tpt_<ULID>`) — the only identifier ever allowed in logs.
  final String trackerId;

  /// `"impression"` or `"click"`.
  final String eventType;

  /// `"any"` or `"specific"`; present on click trackers only.
  final String? matchType;

  /// Template click-event key; present on `specific` click trackers only.
  final String? eventKey;

  /// Fixed HTTPS tracking URL, byte-identical to what the operator stored.
  final String url;

  ThirdPartyTracker({
    required this.trackerId,
    required this.eventType,
    this.matchType,
    this.eventKey,
    required this.url,
  });

  /// Tolerant Reader parse: `null` (instead of throwing) when the entry is not
  /// a map or a required field is missing/retyped — one malformed entry never
  /// breaks the whole response.
  static ThirdPartyTracker? tryFromJson(dynamic json) {
    if (json is! Map) return null;
    final trackerId = json['trackerId'];
    final eventType = json['eventType'];
    final url = json['url'];
    if (trackerId is! String || eventType is! String || url is! String) {
      return null;
    }
    final matchType = json['matchType'];
    final eventKey = json['eventKey'];
    return ThirdPartyTracker(
      trackerId: trackerId,
      eventType: eventType,
      matchType: matchType is String ? matchType : null,
      eventKey: eventKey is String ? eventKey : null,
      url: url,
    );
  }
}

enum TrackingType {
  impression('impression'),
  click('click'),
  custom('custom'),
  videoEvent('videoEvent'),
  completion('completion');

  final String value;
  const TrackingType(this.value);
}

class VastData {
  final String? tagUrl;
  final String? xmlBase64;

  VastData({
    this.tagUrl,
    this.xmlBase64,
  });

  factory VastData.fromJson(Map<String, dynamic> json) {
    return VastData(
      tagUrl: _asString(json['tagUrl']),
      xmlBase64: _asString(json['xmlBase64']),
    );
  }
}
