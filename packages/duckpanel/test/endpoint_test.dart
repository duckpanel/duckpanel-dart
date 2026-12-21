import 'dart:io';

import 'package:duckpanel/duckpanel.dart';
import 'package:duckpanel/src/client.dart' show endpointForTesting;
import 'package:duckpanel/src/endpoint.dart';
import 'package:test/test.dart';

const warning =
    'duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment';

void main() {
  test('init with only a key uses the hosted endpoint', () {
    final client = Duckpanel.init('key');
    addTearDown(client.close);
    expect(endpointForTesting(client), duckpanelDefaultEndpoint);
  });

  test('unset endpoints use the hosted default', () {
    expect(duckpanelDefaultEndpoint, 'https://ingest.duckpanel.io');
    for (final value in [
      const DuckpanelOptions().endpoint,
      null,
      '',
      '   ',
      const String.fromEnvironment('DUCKPANEL_ENDPOINT'),
    ]) {
      expect(resolveEndpoint(value, fail), duckpanelDefaultEndpoint);
    }
  });

  test('explicit bases keep paths and lose trailing slashes', () {
    for (final base in [
      'https://ingest.acme.dev',
      'http://localhost:8090/duckpanel',
    ]) {
      for (final suffix in ['', '/', '///']) {
        expect(resolveEndpoint('$base$suffix', fail), base);
      }
    }
  });

  test('invalid endpoints warn once and refuse', () {
    for (final value in [
      'ftp://x.example',
      'x.example',
      'https://x.example/?a=1',
      'https://x.example/#f',
      42,
      'https:///path',
      'http://bad host',
      'https://x?',
      'https://x#',
    ]) {
      final warnings = <String>[];
      expect(resolveEndpoint(value, warnings.add), isNull);
      expect(warnings, [warning]);
    }
  });

  test('refusal ignores calls and allows a corrected init', () async {
    final warnings = <String>[];
    final invalid = Duckpanel.init(
      'key',
      DuckpanelOptions(endpoint: 'ftp://x', logger: warnings.add),
    );
    expect(warnings, [warning]);
    expect(Duckpanel.current(logger: warnings.add), isNull);
    invalid.track('ignored');
    await invalid.flush();
    expect(invalid.trailSnapshot(), isEmpty);
    await invalid.close();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    server.listen((request) async {
      paths.add(request.uri.toString());
      await request.drain<void>();
      await request.response.close();
    });
    final valid = Duckpanel.init(
      'key',
      DuckpanelOptions(endpoint: 'http://127.0.0.1:${server.port}/prefix/'),
    );
    addTearDown(valid.close);
    valid.track('sent');
    await valid.flush();
    expect(paths, ['/prefix/v1/batch?key=key']);
  });
}
