import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'endpoint.dart';
import 'errors.dart';
import 'storage.dart';
import 'summaries.dart';
import 'transport.dart';
import 'ttl.dart';
import 'validation.dart';
import 'wire.dart';

/// Automatic measurements for platform integrations.
enum PerformanceKind { appStart, screenLoad, hangs, frames, network }

class PerformanceOptions {
  const PerformanceOptions({
    this.appStart = true,
    this.screenLoad = true,
    this.hangs = true,
    this.frames = true,
    this.network = true,
  });

  final bool appStart, screenLoad, hangs, frames, network;
}

class DuckpanelOptions {
  const DuckpanelOptions({
    this.endpoint,
    this.storageDirectory,
    this.logger,
    this.captureErrors = true,
    this.frustration = true,
    this.performance = const PerformanceOptions(),
    this.performanceSampleRate = 1,
    String? environment,
    this.appVersion,
    this.platformProperties = const {},
    this.release,
    this.debugId,
    this.updateId,
    this.beforeSend,
    this.optOutByDefault = false,
    this.ttl,
    this.clock,
    this.monotonicClock,
    this.flushAt = 50,
    this.maxQueuedEvents = 10000,
    this.flushInterval = const Duration(seconds: 10),
    this.requestTimeout = const Duration(seconds: 30),
  }) : explicitEnvironment = environment;

  /// Controls automatic capture in platform integrations. Manual calls remain available.
  final bool captureErrors;

  /// Whether platform integrations report rage clicks, independent of performance sampling.
  final bool frustration;

  final PerformanceOptions performance;

  /// Fraction of installs measuring screen loads, frames and network calls.
  final double performanceSampleRate;

  /// Null when the integration can choose its build-specific default.
  final String? explicitEnvironment;
  String get environment => explicitEnvironment ?? 'production';

  /// Host application version, when known.
  final String? appVersion;

  /// Automatic properties supplied by the host before caller overrides.
  final Map<String, String> platformProperties;
  final String? release, debugId, updateId;
  final Map<String, dynamic>? Function(Map<String, dynamic>)? beforeSend;
  final bool optOutByDefault;
  final Object? ttl;
  final DateTime Function()? clock;

  /// Monotonic time in milliseconds, for tests.
  final double Function()? monotonicClock;
  final String? endpoint;
  final Directory? storageDirectory;
  final void Function(String)? logger;
  final int flushAt, maxQueuedEvents;
  final Duration flushInterval, requestTimeout;
}

class Duckpanel {
  static DuckpanelClient? _instance;

  /// Returns the shared client, warning if called before init.
  static DuckpanelClient? current({void Function(String)? logger}) {
    final client = _instance;
    if (client == null) {
      try {
        (logger ?? stderr.writeln)('duckpanel: call init first');
      } catch (_) {
        // A failing logger must not interrupt the application.
      }
    }
    return client;
  }

  static DuckpanelClient init(
    String key, [
    DuckpanelOptions options = const DuckpanelOptions(),
  ]) {
    final current = _instance;
    if (current != null) {
      current._log('duckpanel: already initialized');
      return current;
    }
    final client = DuckpanelClient(key, options);
    if (client.isInitialized) _instance = client;
    return client;
  }
}

String _uuid() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  return [
    for (int i = 0; i < 16; i++) ...[
      if (const [4, 6, 8, 10].contains(i)) '-',
      bytes[i].toRadixString(16).padLeft(2, '0'),
    ],
  ].join();
}

class DuckpanelClient {
  DuckpanelClient(this._key, this._options) {
    final base = resolveEndpoint(_options.endpoint, _log);
    if (base == null) {
      _closed = true;
      return;
    }
    _endpoint = base;
    _at = _clamp('flush_at', _options.flushAt, 1, 500);
    _cap = _clamp('max_queued_events', _options.maxQueuedEvents, 100, 100000);
    final interval = _clamp(
      'flush_interval',
      _options.flushInterval.inMilliseconds,
      1000,
      600000,
    );
    final rate = _options.performanceSampleRate;
    final effectiveRate = rate.isFinite ? rate.clamp(0.0, 1.0) : 1.0;
    if (rate != effectiveRate) {
      _log('duckpanel: performanceSampleRate adjusted to $effectiveRate');
    }
    _storage = Storage(_options.storageDirectory, _key, _log);
    _state = _storage.read(cap: _cap);
    final sample = _state.sample ??= Random().nextDouble();
    _sampled = sample < effectiveRate;
    _state.anonymous ??= _uuid();
    _state.distinct ??= _state.anonymous;
    if (hasOptedOut()) _state.discard();
    _defaultTtl = validTtl(_options.ttl, _now(), _log);
    _snapshot();
    _interval = Timer.periodic(
      Duration(milliseconds: interval),
      (_) => unawaited(flush()),
    );
    if (_state.queue.length >= _at) {
      unawaited(flush());
    } else if (_state.outbox.isNotEmpty) {
      unawaited(_send());
    }
  }
  String? _endpoint;
  bool get isInitialized => _endpoint != null;
  final String _key;
  final DuckpanelOptions _options;
  String get distinctId => !isInitialized ? '' : _state.distinct!;
  String _session = _uuid();
  String? _markedSession;
  int? _last;
  int _now() => (_options.clock ?? DateTime.now)().millisecondsSinceEpoch;
  late final Map<String, int>? _defaultTtl;
  final _trail = <Json>[];
  List<Json> trailSnapshot() =>
      (jsonDecode(jsonEncode(_trail)) as List).cast<Json>();
  bool hasOptedOut() =>
      isInitialized && (_state.choice ?? _options.optOutByDefault);
  bool get _inactive => _closed || hasOptedOut();
  late final bool _sampled;

  /// Whether platform integrations should collect this measurement.
  bool measures(PerformanceKind kind) {
    try {
      if (_inactive) return false;
      final options = _options.performance;
      return switch (kind) {
        PerformanceKind.appStart => options.appStart,
        PerformanceKind.screenLoad => _sampled && options.screenLoad,
        PerformanceKind.hangs => options.hangs,
        PerformanceKind.frames => _sampled && options.frames,
        PerformanceKind.network => _sampled && options.network,
      };
    } catch (_) {
      return false;
    }
  }

  void optOut() {
    if (_closed) return;
    _retry?.cancel();
    _discardBurst();
    _timers.clear();
    _endWindow(discard: true);
    _state.choice = true;
    _state.discard();
    _trail.clear();
    _snapshot();
  }

  void optIn() {
    if (_closed) return;
    _state.choice = false;
    _trail.clear();
    _snapshot();
  }

  void reset() {
    if (_closed) return;
    _state.distinct = _state.anonymous = _uuid();
    _state.registered.clear();
    _state.groups.clear();
    _session = _uuid();
    _last = null;
    _trail.clear();
    _snapshot();
  }

  /// Remembers an account for subsequent events, or forgets it when [id]
  /// is null. Supply [properties] to update the account's properties too.
  void group(Object? type, Object? id, {Object? properties}) {
    if (_inactive) return;
    if (type is! String || !RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(type)) {
      _log('duckpanel: invalid group type, ignored');
      return;
    }
    if (id == null) {
      _state.groups.remove(type);
      _snapshot();
      return;
    }
    if (id is! String ||
        id.isEmpty ||
        id.runes.length > 255 ||
        (!_state.groups.containsKey(type) && _state.groups.length >= 5)) {
      _log('duckpanel: invalid group id or too many groups, ignored');
      return;
    }
    if (properties == null) {
      _state.groups[type] = id;
      _snapshot();
      return;
    }
    if (properties is! Map) {
      _log('duckpanel: expected group properties to be an object, ignored');
      return;
    }
    try {
      _enqueue(
        r'$group_set',
        {
          r'$group_type': type,
          r'$group_id': id,
          r'$set': jsonDecode(jsonEncode(properties)) as Json,
        },
        null,
        updatedGroups: {..._state.groups, type: id},
      );
    } catch (_) {
      _log('duckpanel: invalid group properties, ignored');
    }
  }

  Json _callerProperties(Object? properties) {
    final props = jsonDecode(jsonEncode(properties)) as Json;
    _removeReserved(props);
    return props;
  }

  void _removeReserved(Json props) {
    final count = props.length;
    props.removeWhere((key, _) => reservedProperties.contains(key));
    if (props.length != count) {
      _log('duckpanel: reserved properties ignored');
    }
  }

  void register(Object? properties) {
    if (_inactive) return;
    try {
      final merged = {..._state.registered, ..._callerProperties(properties)};
      if (!validateEvent('register', merged, _log) || _inactive) return;
      _state.registered = merged;
      _snapshot();
    } catch (_) {
      _log('duckpanel: invalid super properties');
    }
  }

  void identify(Object? id) {
    if (_inactive) return;
    if (id is! String || id.isEmpty) {
      _log('duckpanel: identify needs a user id');
      return;
    }
    if (id == distinctId) return;
    _state.distinct = id;
    _snapshot();
    track(r'$identify', properties: {r'$anon_distinct_id': _state.anonymous});
  }

  void setUserProperties(Object? props) => _update(r'$set', props);
  void setOnce(Object? props) => _update(r'$set_once', props);
  void _update(String name, Object? props) {
    if (_inactive) return;
    if (props is! Map) {
      _log('duckpanel: expected properties');
      return;
    }
    track(name, properties: {name: props});
  }

  void increment(Object? name, [Object? by = 1]) {
    if (_inactive) return;
    if (name is! String || name.isEmpty || by is! num || !by.isFinite) {
      _log('duckpanel: invalid increment');
      return;
    }
    _update(r'$add', {name: by});
  }

  static final _auto = {
    r'$platform': Platform.operatingSystem,
    r'$os': Platform.operatingSystem,
    r'$os_version': Platform.operatingSystemVersion,
    r'$locale': _locale(),
  };
  static String _locale() {
    final tag = Platform.localeName
        .split(RegExp('[.@]'))
        .first
        .replaceAll('_', '-');
    return RegExp(r'^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$').hasMatch(tag) &&
            tag != 'POSIX'
        ? tag
        : 'und';
  }

  final _clock = Stopwatch()..start();
  late final int _at, _cap;
  late final Storage _storage;
  late final DeliveryState _state;
  late final Timer _interval;
  Timer? _retry;
  Timer? _snapshotTimer;
  Future<void> _sending = Future.value();
  bool _closed = false;

  void _log(String message) {
    try {
      (_options.logger ?? stderr.writeln)(message);
    } catch (_) {}
  }

  int _clamp(String name, int value, int low, int high) {
    final result = value.clamp(low, high);
    if (result != value) _log('duckpanel: $name clamped to $result');
    return result;
  }

  String? _screen;

  /// Sets the current screen. The name is sent as given, so keep IDs out.
  /// Use `routeName` for path-based routes.
  void screen(Object? name) {
    if (_closed) return;
    try {
      if (name is! String || name.isEmpty) {
        _log('duckpanel: invalid screen name, ignored');
        return;
      }
      final value = String.fromCharCodes(name.runes.take(200));
      if (value.length < name.length) {
        _log('duckpanel: screen name cut to 200 characters');
      }
      _screen = value;
      if (!_inactive) _crumb(_now(), 'screen', value);
    } catch (_) {
      _log('duckpanel: failed to record screen');
    }
  }

  void _crumb(int now, String kind, String message, [Json? data]) {
    final crumb = <String, dynamic>{
      't': now,
      'kind': kind,
      'message': message,
      'data': ?data,
    };
    if (utf8.encode(jsonEncode(crumb)).length > 2048) crumb.remove('data');
    _trail.add(crumb);
    if (_trail.length > 100) _trail.removeAt(0);
  }

  void track(Object? event, {Object? properties = const {}, Object? ttl}) {
    if (_inactive) return;
    try {
      if (event is String && reservedEvents.contains(event)) {
        final kind = event == r'$error' ? 'report' : 'event';
        _log("duckpanel: $event is the SDK's own $kind name, ignored");
        return;
      }
      final caller = _callerProperties(properties);
      _enqueue(event, caller, ttl);
    } catch (_) {
      _log('duckpanel: invalid event, ignored');
    }
  }

  final _timers = <String, double>{};
  double _monotonicNow() =>
      _options.monotonicClock?.call() ?? _clock.elapsedMicroseconds / 1000;

  /// Starts or restarts a named timer. Up to 100 timers can run at once.
  void time(Object? name) {
    if (_inactive) return;
    try {
      if (name is! String ||
          name.isEmpty ||
          name.runes.take(256).length > 255) {
        _log('duckpanel: timer name must contain 1 to 255 characters');
        return;
      }
      if (_timers.containsKey(name)) {
        _log('duckpanel: timer already running, restarting');
      } else if (_timers.length >= 100) {
        _log('duckpanel: already running 100 timers, ignored');
        return;
      }
      final start = _monotonicNow();
      if (!_inactive) _timers[name] = start;
    } catch (_) {
      _log('duckpanel: failed to start timer');
    }
  }

  /// Stops a timer and records its duration in milliseconds, up to 24 hours.
  /// Property names starting with a dollar sign are reserved.
  void timeEnd(Object? name, {Object? properties = const {}}) {
    if (_inactive) return;
    try {
      final start = name is String ? _timers.remove(name) : null;
      if (start == null) {
        _log('duckpanel: timer not running, ignored');
        return;
      }
      final ms = (_monotonicNow() - start).round();
      if (ms < 0 || ms > 86400000) {
        _log('duckpanel: timer duration outside 0 to 24 hours, ignored');
        return;
      }
      _queuePerformance(r'$timing', {
        r'$name': name,
        r'$duration_ms': ms,
      }, caller: jsonDecode(jsonEncode(properties)) as Json);
    } catch (_) {
      _log('duckpanel: invalid timing, ignored');
    }
  }

  Summaries? _window;
  Timer? _windowTimer;
  static const _minute = Duration(minutes: 1);

  /// Record a frame duration in milliseconds for platform integrations.
  void recordFrame(double ms) {
    if (!measures(PerformanceKind.frames)) return;
    try {
      final value = ms.round();
      if (value < 0) throw ArgumentError();
      _currentWindow().frame(_screen ?? 'unknown', value);
    } catch (_) {
      _log('duckpanel: invalid frame measurement, ignored');
    }
  }

  /// Record a named request and its duration in milliseconds for platform integrations.
  void recordCall(String endpoint, String method, double ms, {int? status}) {
    if (!measures(PerformanceKind.network)) return;
    try {
      final value = ms.round();
      if (value < 0) throw ArgumentError();
      _currentWindow().call(endpoint, method, value, status);
    } catch (_) {
      _log('duckpanel: invalid call measurement, ignored');
    }
  }

  Summaries _currentWindow() {
    final now = _monotonicNow();
    final window = _window;
    if (window != null) {
      if (now - window.start < _minute.inMilliseconds) return window;
      _endWindow();
    }
    if (_inactive || !now.isFinite) throw StateError('Cannot open window');
    _windowTimer = Timer(_minute, _runDue);
    return _window = Summaries(now);
  }

  Timer? _burstTimer;
  late ({double x, double y, double width, double height, String target})
  _first;
  late double _lastClick;
  int _clicks = 0;
  String? _rageSession;
  int _rageCount = 0;
  final _lastRage = <String, double>{};

  /// Records a click for platform integrations. Coordinates and viewport
  /// [width] and [height] are in logical pixels. Supply only a structural
  /// description in [target], never text content or user input.
  void recordClick({
    required double x,
    required double y,
    required double width,
    required double height,
    required String target,
  }) {
    if (_inactive ||
        !_options.frustration ||
        !x.isFinite ||
        !y.isFinite ||
        !width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0 ||
        target.isEmpty) {
      return;
    }
    final now = _monotonicNow();
    if (_clicks > 0) {
      final dx = x - _first.x;
      final dy = y - _first.y;
      if (now - _lastClick > 1000 || dx * dx + dy * dy > 30 * 30) {
        _endBurst(now);
      }
    }
    if (_clicks == 0) {
      _first = (
        x: x,
        y: y,
        width: width,
        height: height,
        target: String.fromCharCodes(target.runes.take(120)),
      );
    }
    _lastClick = now;
    _clicks = min(50, _clicks + 1);
    if (_clicks == 3) {
      _burstTimer = Timer(const Duration(seconds: 1), _checkBurst);
    }
  }

  void _discardBurst() {
    _burstTimer?.cancel();
    _burstTimer = null;
    _clicks = 0;
  }

  void _checkBurst() {
    if (_clicks == 0) return;
    final now = _monotonicNow();
    final remaining = 1000 - (now - _lastClick);
    if (remaining <= 0) {
      _endBurst(now);
    } else if (_clicks >= 3) {
      _burstTimer?.cancel();
      _burstTimer = Timer(
        Duration(milliseconds: remaining.ceil()),
        _checkBurst,
      );
    }
  }

  void _endBurst(double now) {
    final count = _clicks;
    _discardBurst();
    if (count < 3 || _inactive) return;
    _lastRage.removeWhere((_, time) => now - time >= 5000);
    if (_lastRage.containsKey(_first.target)) return;
    if (_rageSession != _sessionAt(_now())) _rageCount = 0;
    if (_rageCount >= 10) return;

    int position(double value, double size) =>
        (value / size * 1000).clamp(0, 1000).round();
    _queuePerformance(r'$frustration', {
      r'$kind': 'rage_click',
      r'$target': _first.target,
      r'$x': position(_first.x, _first.width),
      r'$y': position(_first.y, _first.height),
      r'$count': count,
      r'$screen_name': ?_screen,
    });
    _rageSession = _session;
    _rageCount++;
    _lastRage[_first.target] = now;
  }

  void _runDue() {
    final window = _window;
    if (window == null) return;
    try {
      final remaining =
          _minute.inMilliseconds - (_monotonicNow() - window.start);
      if (remaining <= 0) {
        _endWindow();
      } else {
        _windowTimer?.cancel();
        _windowTimer = Timer(Duration(milliseconds: remaining.ceil()), _runDue);
      }
    } catch (_) {
      _endWindow(discard: true);
      _log('duckpanel: invalid summary clock, window dropped');
    }
  }

  void _endWindow({bool discard = false}) {
    _windowTimer?.cancel();
    _windowTimer = null;
    final window = _window;
    _window = null;
    if (discard || window == null) return;
    try {
      window.frames.forEach((scene, buckets) {
        _queuePerformance(r'$frame_stats', {
          r'$scene': scene,
          r'$buckets': buckets,
        }, summary: true);
      });
      window.calls.forEach((key, stats) {
        _queuePerformance(r'$network_stats', {
          r'$endpoint': key.$1,
          r'$method': key.$2,
          r'$buckets': stats.buckets,
          r'$failed': stats.failed,
        }, summary: true);
      });
    } catch (_) {
      _log('duckpanel: could not queue summaries');
    }
  }

  /// End the current window and flush for platform integrations going into the background.
  Future<void> background() async {
    try {
      _endWindow();
      await flush();
    } catch (_) {
      _log('duckpanel: background flush failed');
    }
  }

  Json get _releaseProperties => {
    r'$release': ?_options.release,
    r'$update_id': ?_options.updateId,
    if (_options.environment != 'production')
      r'$environment': _options.environment,
  };

  void _queuePerformance(
    String event,
    Json fields, {
    Json caller = const {},
    bool summary = false,
  }) {
    if (_inactive) return;
    if (caller.keys.any((key) => key.startsWith(r'$'))) {
      _log('duckpanel: reserved performance property, event dropped');
      return;
    }
    final now = _now();
    final session = summary ? null : _sessionAt(now);
    final props = <String, dynamic>{
      for (final key in const [
        r'$platform',
        r'$os',
        r'$os_version',
        r'$app_version',
        r'$device_model',
      ])
        key: ?(_options.platformProperties[key] ?? _auto[key]),
      r'$app_version': ?_options.appVersion,
      ..._releaseProperties,
      r'$session_id': ?session,
      if (session != null && session != _markedSession) r'$session_start': true,
      ...caller,
      ...fields,
    };
    if (!validateEvent(event, props, _log) || _inactive) return;
    if (session != null) {
      _session = session;
      _last = now;
    }
    _deliver(event, now, props);
  }

  final _limiter = ErrorLimiter();

  /// Platform hooks set [handled] to false for uncaught errors.
  void captureError(
    Object? error,
    StackTrace stackTrace, {
    Object? context,
    bool handled = true,
  }) {
    if (_inactive) return;
    try {
      final report = <String, dynamic>{
        r'$error_type': error.runtimeType.toString(),
        r'$error_message': error.toString(),
        r'$frames': parseFrames(stackTrace),
        r'$trail': trailSnapshot(),
        r'$screen_name': ?_screen,
        r'$handled': handled,
        r'$mechanism': 'exception',
        r'$fatal': false,
        r'$repeats': 0,
        r'$environment': _options.environment,
        r'$release': ?_options.release,
        r'$debug_id': ?_options.debugId,
        r'$update_id': ?_options.updateId,
      };
      if (context != null) {
        try {
          report[r'$context'] = jsonDecode(jsonEncode(context)) as Json;
        } catch (_) {
          _log('duckpanel: invalid error context, ignored');
        }
      }
      final hook = _options.beforeSend;
      final edited = hook == null ? report : hook(report);
      if (edited == null || _inactive) return;
      final cleaned = Map<String, dynamic>.of(edited);
      _removeReserved(cleaned);
      _enqueue(r'$error', normalizeReport(cleaned), null, isError: true);
    } catch (_) {
      _log('duckpanel: invalid error report, ignored');
    }
  }

  void _enqueue(
    Object? event,
    Json caller,
    Object? ttl, {
    bool isError = false,
    Map<String, String>? updatedGroups,
  }) {
    if (_inactive) return;
    final now = _now();
    final session = _sessionAt(now);
    final groups = updatedGroups ?? _state.groups;
    final automatic = {
      ..._auto,
      ..._options.platformProperties,
      if (groups.isNotEmpty) r'$groups': {...groups},
      r'$app_version': ?_options.appVersion,
      if (!isError) ..._releaseProperties,
      if (!isError) r'$screen_name': ?_screen,
      r'$session_id': session,
      if (session != _markedSession) r'$session_start': true,
    };
    final Json props;
    if (isError) {
      final repeats = _limiter.admit(fingerprint(caller), now);
      if (repeats == null) return;
      caller[r'$repeats'] = repeats;
      props = fitReport(caller, automatic, _state.registered);
    } else {
      props = {..._state.registered, ...automatic, ...caller};
      if (!validateEvent(event, props, _log)) return;
    }
    final override = (event as String).startsWith(r'$')
        ? null
        : validTtl(ttl, now, _log);
    if (_inactive) return;
    if (updatedGroups != null) {
      _state.groups = updatedGroups;
      _snapshot();
    }
    _session = session;
    _last = now;
    _crumb(now, 'event', event, isError ? null : caller);
    _deliver(event, now, props, override);
  }

  void _deliver(
    String event,
    int now,
    Json props, [
    Map<String, int>? override,
  ]) {
    final days = [
      for (final t in [_defaultTtl, override])
        if (t != null) eventTtlDays(t, now),
    ];
    _state.queue.add(
      wireEvent(
        event: event,
        time: now,
        distinctId: distinctId,
        props: props,
        ttlDays: days.isEmpty ? null : days.reduce(min),
      ),
    );
    if (props[r'$session_start'] == true) _markedSession = _session;
    _state.total++;
    _storage.append(_state, _state.queue.last);
    _state.trim(_cap);
    if (_state.queue.length >= _at) {
      unawaited(flush());
    } else {
      // Bound the window from the first pending event even under steady traffic.
      _snapshotTimer ??= Timer(const Duration(milliseconds: 100), _snapshot);
    }
  }

  void _snapshot() {
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _storage.save(_state);
  }

  String _sessionAt(int now) =>
      _last != null && now - _last! > 1800000 ? _uuid() : _session;

  /// Count a platform resume as activity, renewing an idle session.
  void resume() {
    if (_inactive) return;
    final now = _now();
    _session = _sessionAt(now);
    _last = now;
  }

  /// Register synchronous cleanup for platform listeners on close.
  void addCloseListener(void Function() listener) {
    if (!_closed) _closeListeners.add(listener);
  }

  final _closeListeners = <void Function()>[];

  Future<void> flush() {
    if (_inactive) return _sending;
    while (_state.queue.isNotEmpty) {
      final events = _state.queue.take(_at).toList();
      final id = _uuid();
      final body = batchBody(
        batchId: id,
        events: events,
        dropped: _state.dropped,
      );
      final bytes = gzip.encode(utf8.encode(body));
      _state.outbox.add(Batch(id, bytes, events.length));
      _state.queue.removeRange(0, events.length);
      _state.dropped = 0;
    }
    _snapshot();
    return _send();
  }

  // Serialize attempts. Recheck membership after each await because an
  // eviction may invalidate even the batch currently on the socket.
  bool _scheduled = false;
  Future<void> _send() {
    if (_scheduled) return _sending;
    _scheduled = true;
    return _sending = _sending.then((_) => _drain());
  }

  Future<void> _drain() async {
    _scheduled = false;
    _retry?.cancel();
    for (final batch in _state.outbox.toList()) {
      if (!_state.outbox.contains(batch) ||
          batch.due > _clock.elapsedMilliseconds) {
        continue;
      }
      final retry = await shouldRetry(
        _endpoint!,
        _key,
        batch.bytes,
        _options.requestTimeout,
      );
      if (!_state.outbox.contains(batch)) continue;
      if (retry) {
        batch.due =
            _clock.elapsedMilliseconds +
            backoff(batch.attempts++).inMilliseconds;
      } else {
        _state.outbox.remove(batch);
        _state.total -= batch.count;
      }
      _snapshot();
    }
    if (!_closed && _state.outbox.isNotEmpty) {
      final next = _state.outbox.map((b) => b.due).reduce(min);
      _retry = Timer(
        Duration(milliseconds: next - _clock.elapsedMilliseconds),
        () => unawaited(_send()),
      );
    }
  }

  /// Wait for pending attempts and leave retryable work on disk.
  Future<void> close() {
    if (_closed) return _sending;
    _discardBurst();
    _timers.clear();
    _interval.cancel();
    _endWindow();
    _retry?.cancel();
    final done = flush();
    _closed = true;
    if (identical(Duckpanel._instance, this)) Duckpanel._instance = null;
    for (final listener in _closeListeners) {
      try {
        listener();
      } catch (_) {
        _log('duckpanel: close listener failed');
      }
    }
    _closeListeners.clear();
    return done;
  }
}

String? endpointForTesting(DuckpanelClient client) => client._endpoint;

void runDueForTesting(DuckpanelClient client) {
  client._runDue();
  client._checkBurst();
}

bool summaryTimerActiveForTesting(DuckpanelClient client) =>
    client._windowTimer?.isActive ?? false;
(String, int?) sessionForTesting(DuckpanelClient client) =>
    (client._session, client._last);
