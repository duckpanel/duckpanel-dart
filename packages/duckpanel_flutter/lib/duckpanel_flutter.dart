import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:duckpanel/duckpanel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'src/frustration.dart';

export 'src/frustration.dart' show DuckpanelNoFrustration;

export 'package:duckpanel/duckpanel.dart' show duckpanelDefaultEndpoint;

abstract final class DuckpanelFlutter {
  static AppLifecycleListener? _listener;

  /// Uses application support for persistence unless a directory was supplied.
  static Future<DuckpanelClient> init(
    String key, [
    DuckpanelOptions options = const DuckpanelOptions(),
  ]) async {
    final directory = kIsWeb
        ? null
        : options.storageDirectory ?? await getApplicationSupportDirectory();
    final info = options.appVersion == null || options.release == null
        ? await _packageInfo()
        : null;
    final version = info?.version ?? '';
    final build = info?.buildNumber ?? '';
    final client = Duckpanel.init(
      key,
      DuckpanelOptions(
        endpoint: options.endpoint,
        storageDirectory: directory,
        logger: options.logger,
        captureErrors: options.captureErrors,
        environment:
            options.explicitEnvironment ??
            (kDebugMode ? 'development' : 'production'),
        appVersion: options.appVersion ?? (version.isEmpty ? null : version),
        platformProperties: await _properties(),
        release:
            options.release ??
            (version.isNotEmpty && build.isNotEmpty
                ? '$version ($build)'
                : null),
        debugId: options.debugId,
        updateId: options.updateId,
        beforeSend: options.beforeSend,
        optOutByDefault: options.optOutByDefault,
        ttl: options.ttl,
        clock: options.clock,
        frustration: options.frustration,
        monotonicClock: options.monotonicClock,
        flushAt: options.flushAt,
        maxQueuedEvents: options.maxQueuedEvents,
        flushInterval: options.flushInterval,
        requestTimeout: options.requestTimeout,
      ),
    );
    if (client.isInitialized && _listener == null) {
      if (options.frustration) listenForClicks(client);
      if (options.captureErrors) _installErrorHandlers(client);
      _listener = AppLifecycleListener(
        onStateChange: (state) {
          switch (state) {
            case AppLifecycleState.hidden:
            case AppLifecycleState.paused:
            case AppLifecycleState.detached:
              // flush saves synchronously before scheduling network work.
              unawaited(client.flush());
            case AppLifecycleState.resumed:
              client.resume();
            case AppLifecycleState.inactive:
              break;
          }
        },
      );
      client.addCloseListener(() {
        _listener?.dispose();
        _listener = null;
      });
    }
    return client;
  }
}

void _installErrorHandlers(DuckpanelClient client) {
  final dispatcher = PlatformDispatcher.instance;
  final flutter = FlutterError.onError;
  final platform = dispatcher.onError;

  void onFlutterError(FlutterErrorDetails details) {
    client.captureError(
      details.exception,
      // Skip this handler and FlutterError.reportError when no stack was supplied.
      details.stack ??
          StackTrace.fromString(
            StackTrace.current.toString().split('\n').skip(2).join('\n'),
          ),
      handled: false,
    );
    flutter?.call(details);
  }

  bool onPlatformError(Object error, StackTrace stack) {
    client.captureError(error, stack, handled: false);
    return platform?.call(error, stack) ?? false;
  }

  FlutterError.onError = onFlutterError;
  dispatcher.onError = onPlatformError;
  client.addCloseListener(() {
    if (identical(FlutterError.onError, onFlutterError)) {
      FlutterError.onError = flutter;
    }
    if (identical(dispatcher.onError, onPlatformError)) {
      dispatcher.onError = platform;
    }
  });
}

Future<PackageInfo?> _packageInfo() async {
  try {
    return await PackageInfo.fromPlatform();
  } on Exception {
    return null;
  }
}

Future<Map<String, String>> _properties() async {
  final target = kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();
  final views = WidgetsBinding.instance.platformDispatcher.views;
  final props = {
    r'$platform': target,
    r'$os': target,
    if (!kIsWeb) r'$os_version': Platform.operatingSystemVersion.toLowerCase(),
  };
  if (views.isNotEmpty) {
    final view = views.first;
    final size = view.physicalSize / view.devicePixelRatio;
    props[r'$screen'] = '${size.width.round()}x${size.height.round()}';
  }
  final plugin = DeviceInfoPlugin();
  try {
    switch (target) {
      case 'android':
        final info = await plugin.androidInfo;
        props[r'$device_model'] = info.model;
        props[r'$os_version'] = info.version.release.toLowerCase();
      case 'ios':
        final info = await plugin.iosInfo;
        props[r'$device_model'] = info.model;
        props[r'$os_version'] = info.systemVersion.toLowerCase();
      case 'macos':
        final info = await plugin.macOsInfo;
        props[r'$device_model'] = info.model;
        props[r'$os_version'] = info.osRelease.toLowerCase();
    }
  } on Exception {
    // Device metadata is optional when the plugin is unavailable.
  }
  return props;
}
