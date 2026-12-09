import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the native secure web view reports for one surface id.
enum SurfaceEventKind { message, renderGone, loadFailed }

/// Why the main frame of a surface failed to load.
enum LoadFailureKind {
  /// The server answered the main frame with an HTTP error ([LoadFailure.httpStatus]).
  http,

  /// The main frame could not be fetched and there is no HTTP status.
  network,

  /// The SDK's own navigation guard refused a main-frame load.
  blocked,
}

/// The reason of a [SurfaceEventKind.loadFailed] event. On the wire it is the
/// event's `text`: `http:<status>`, `network` or `blocked`; an older plugin
/// that sends none reads as [LoadFailureKind.network].
@immutable
class LoadFailure {
  const LoadFailure._(this.kind, [this.httpStatus]);

  /// The server answered the main frame with [status] (>= 400).
  const LoadFailure.http(int status) : this._(LoadFailureKind.http, status);

  /// The main frame could not be fetched.
  const LoadFailure.network() : this._(LoadFailureKind.network);

  /// The SDK's own navigation guard refused a main-frame load.
  const LoadFailure.blocked() : this._(LoadFailureKind.blocked);

  /// Reads the wire text; anything unknown is a network failure.
  factory LoadFailure.parse(String? text) {
    if (text == 'blocked') return const LoadFailure.blocked();
    if (text != null && text.startsWith('http:')) {
      final status = int.tryParse(text.substring(5));
      if (status != null) return LoadFailure.http(status);
    }
    return const LoadFailure.network();
  }

  final LoadFailureKind kind;

  /// The HTTP status, only for [LoadFailureKind.http].
  final int? httpStatus;

  @override
  bool operator ==(Object other) =>
      other is LoadFailure &&
      other.kind == kind &&
      other.httpStatus == httpStatus;

  @override
  int get hashCode => Object.hash(kind, httpStatus);

  @override
  String toString() => 'LoadFailure(${kind.name}, $httpStatus)';
}

/// One event from a native surface. [text] is set only for
/// [SurfaceEventKind.message]: it is untrusted web content, so it only ever goes
/// to the bridge validator and never to a log. [failure] is set only for
/// [SurfaceEventKind.loadFailed]; absent, it reads as a network failure.
@immutable
class SurfaceEvent {
  const SurfaceEvent(this.id, this.kind, [this.text, this.failure]);

  final String id;
  final SurfaceEventKind kind;
  final String? text;
  final LoadFailure? failure;

  @override
  String toString() => 'SurfaceEvent($id, ${kind.name})';
}

/// The Dart side of the native web views that host Lead Generation forms: one
/// view per id, locked to the launch URL's origin. Internal: not exported.
///
/// The controller is written against this seam; the real implementation talks to
/// the plugin over `admoai/lead_form`, and the tests use a fake.
abstract class LeadFormSurface {
  const LeadFormSurface();

  /// The plugin-backed surface.
  static LeadFormSurface get platform => PlatformLeadFormSurface.instance;

  /// Creates the view for [id] and starts loading [url] in it.
  Future<void> create(String id, Uri url);

  /// Sends one bridge text to the page of [id].
  Future<void> post(String id, String text);

  /// Removes the bridge and destroys the view of [id]. Safe to repeat.
  Future<void> destroy(String id);

  /// Events of every surface; consumers filter by id.
  Stream<SurfaceEvent> get events;

  static Future<bool>? _supported;
  static bool _supportedKnown = false;
  static bool _supportedValue = false;

  /// Whether this device can host the secure form view, asked once and cached.
  /// `false` on any platform exception or when the plugin is missing: the SDK
  /// never advertises Lead Generation on a device that cannot host it.
  static Future<bool> isSupported() => _supported ??= _check();

  /// The cached answer of [isSupported]: `false` until it has completed.
  static bool get isSupportedCached => _supportedKnown && _supportedValue;

  /// Whether [isSupported] has answered that this device cannot host the form.
  /// `false` while the answer is pending.
  static bool get isKnownUnsupported => _supportedKnown && !_supportedValue;

  static Future<bool> _check() async {
    var answer = false;
    try {
      answer = await PlatformLeadFormSurface.channel
              .invokeMethod<bool>('isSupported') ==
          true;
    } catch (_) {
      answer = false;
    }
    _supportedValue = answer;
    _supportedKnown = true;
    return answer;
  }

  /// The device turned out unable to create the view: from now on it does not
  /// host the form, so the SDK stops declaring support for this process.
  /// Returns true the first time (so the caller warns once).
  static bool markUnavailable() {
    final first = !(_supportedKnown && !_supportedValue);
    _supported = Future<bool>.value(false);
    _supportedKnown = true;
    _supportedValue = false;
    return first;
  }

  /// Sets the cached support answer. For tests.
  @visibleForTesting
  static void setSupportedForTesting(bool supported) {
    _supported = Future<bool>.value(supported);
    _supportedKnown = true;
    _supportedValue = supported;
  }

  /// Forgets the cached [isSupported] answer. For tests.
  @visibleForTesting
  static void resetSupportForTesting() {
    _supported = null;
    _supportedKnown = false;
    _supportedValue = false;
  }
}

/// The real surface: method calls to the plugin, events back on the same channel.
class PlatformLeadFormSurface extends LeadFormSurface {
  PlatformLeadFormSurface._() {
    channel.setMethodCallHandler(_onCall);
  }

  static final PlatformLeadFormSurface instance = PlatformLeadFormSurface._();

  @visibleForTesting
  static const MethodChannel channel = MethodChannel('admoai/lead_form');

  /// The platform view type registered by the plugin.
  static const String viewType = 'admoai/lead_form_view';

  final StreamController<SurfaceEvent> _events =
      StreamController<SurfaceEvent>.broadcast();

  @override
  Stream<SurfaceEvent> get events => _events.stream;

  @override
  Future<void> create(String id, Uri url) =>
      channel.invokeMethod<void>('create', {'id': id, 'url': url.toString()});

  @override
  Future<void> post(String id, String text) =>
      channel.invokeMethod<void>('post', {'id': id, 'text': text});

  @override
  Future<void> destroy(String id) =>
      channel.invokeMethod<void>('destroy', {'id': id});

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'event') return null;
    final args = call.arguments;
    if (args is! Map) return null;
    final id = args['id'], kind = args['kind'], text = args['text'];
    if (id is! String) return null;
    switch (kind) {
      case 'message':
        if (text is String) {
          _events.add(SurfaceEvent(id, SurfaceEventKind.message, text));
        }
      case 'renderGone':
        _events.add(SurfaceEvent(id, SurfaceEventKind.renderGone));
      case 'loadFailed':
        _events.add(SurfaceEvent(id, SurfaceEventKind.loadFailed, null,
            LoadFailure.parse(text is String ? text : null)));
    }
    return null;
  }
}
