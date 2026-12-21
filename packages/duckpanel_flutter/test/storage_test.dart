import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.support);
  final Directory support;

  @override
  Future<String> getApplicationSupportPath() async => support.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  setUp(() async {
    support = await Directory.systemTemp.createTemp();
    addTearDown(() => support.delete(recursive: true));
    final previous = PathProviderPlatform.instance;
    addTearDown(() => PathProviderPlatform.instance = previous);
    PathProviderPlatform.instance = _Paths(support);
  });

  test('init accepts just the project key', () async {
    final client = await DuckpanelFlutter.init('key');
    addTearDown(client.close);
    expect(client.isInitialized, isTrue);
  });

  test('init persists opt-out under application support', () async {
    const endpoint = 'http://127.0.0.1:0';
    final client = await DuckpanelFlutter.init(
      'key',
      const DuckpanelOptions(endpoint: endpoint),
    );
    client.optOut();
    await client.close();

    final reopened = DuckpanelClient(
      'key',
      DuckpanelOptions(endpoint: endpoint, storageDirectory: support),
    );
    addTearDown(reopened.close);
    expect(reopened.hasOptedOut(), isTrue);
  });
}
