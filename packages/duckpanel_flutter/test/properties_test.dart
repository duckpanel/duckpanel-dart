import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'saved_state.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<Map> capture({
    String? version,
    String? environment,
    String? release,
    bool track = false,
  }) async {
    final dir = Directory.current.createTempSync('.properties-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final client = await DuckpanelFlutter.init(
      'key',
      DuckpanelOptions(
        endpoint: 'http://127.0.0.1:0',
        storageDirectory: dir,
        appVersion: version,
        release: release,
        environment: environment,
      ),
    );
    addTearDown(client.close);
    if (track) {
      client.track('open');
    } else {
      client.captureError('error', StackTrace.current);
    }
    final file = stateFile(dir);
    return pendingEvents(file)[0]['props'] as Map;
  }

  test('tracked release uses package version and build', () async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/package_info'),
      (_) async => {'version': '3.2.1', 'buildNumber': '42'},
    );
    expect((await capture(track: true))[r'$release'], '3.2.1 (42)');
  });

  test('explicit release overrides package metadata', () async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/package_info'),
      (_) async => {'version': '3.2.1', 'buildNumber': '42'},
    );
    expect((await capture(track: true, release: 'r'))[r'$release'], 'r');
  });

  test('empty package build omits release', () async {
    PackageInfo.setMockInitialValues(
      appName: '',
      packageName: '',
      version: '3.2.1',
      buildNumber: '',
      buildSignature: '',
    );
    expect(await capture(track: true), isNot(contains(r'$release')));
  });

  for (final target in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
  ]) {
    test('automatic properties on ${target.name}', () async {
      debugDefaultTargetPlatformOverride = target;
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/package_info'),
        (_) async => {'version': '3.2.1'},
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/device_info'),
        (_) async => {
          for (final key
              in 'name systemName localizedModel computerName hostName arch kernelVersion board bootloader brand device display fingerprint hardware host id manufacturer product tags type'
                  .split(' '))
            key: '',
          for (final key
              in 'freeDiskSize totalDiskSize physicalRamSize availableRamSize majorVersion minorVersion patchVersion activeCPUs memorySize cpuFrequency time'
                  .split(' '))
            key: 1,
          'model': 'example',
          'modelName': 'example',
          'systemVersion': '16B',
          'osRelease': '16B',
          'isPhysicalDevice': true,
          'isiOSAppOnMac': false,
          'isiOSAppOnVision': false,
          'isLowRamDevice': false,
          'utsname': {
            'sysname': '',
            'nodename': '',
            'release': '',
            'version': '',
            'machine': '',
          },
          'version': {
            'release': '16B',
            'sdkInt': 32,
            'codename': '',
            'incremental': '',
          },
        },
      );
      final view = binding.platformDispatcher.views.first;
      view.devicePixelRatio = 2;
      view.physicalSize = const Size(780, 1688);
      addTearDown(view.reset);
      final props = await capture();
      expect(props[r'$platform'], target.name.toLowerCase());
      expect(props[r'$os'], target.name.toLowerCase());
      expect(props[r'$os_version'], '16b');
      expect(props[r'$device_model'], 'example');
      expect(props[r'$screen'], '390x844');
      expect(props[r'$app_version'], '3.2.1');
      expect(props[r'$environment'], 'development');
    });
  }
  test('explicit version and production win', () async {
    final props = await capture(version: '9', environment: 'production');
    expect(props[r'$app_version'], '9');
    expect(props[r'$environment'], 'production');
  });
  test('no package version omits app version', () async {
    void mockVersion(String version) => PackageInfo.setMockInitialValues(
      appName: '',
      packageName: '',
      version: version,
      buildNumber: '',
      buildSignature: '',
    );
    // PackageInfo caches the first successful read across tests.
    addTearDown(() => mockVersion('3.2.1'));
    mockVersion('');
    expect(await capture(), isNot(contains(r'$app_version')));
  });
}
