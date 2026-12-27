// Receives SDK batches on 127.0.0.1 and appends each event as a JSON line.
// With a third argument it also answers `PUT /v1/releases/<name>` and appends
// each registered name to that file.
// Usage: dart run tool/collector.dart <port> <events.jsonl> [<releases.txt>]
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final out = File(args[1]);
  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    int.parse(args[0]),
  );
  stdout.writeln('collector listening on ${server.port}');
  await for (final request in server) {
    final bytes = await request.fold<List<int>>([], (a, b) => a..addAll(b));
    final path = request.uri.pathSegments;
    if (args.length > 2 &&
        request.method == 'PUT' &&
        path.length == 3 &&
        path[0] == 'v1' &&
        path[1] == 'releases') {
      File(
        args[2],
      ).writeAsStringSync('${path[2]}\n', mode: FileMode.append, flush: true);
      stdout.writeln('PUT ${request.uri.path} ${utf8.decode(bytes)} -> 201');
      request.response.statusCode = 201;
      await request.response.close();
      continue;
    }
    try {
      final raw = bytes.length > 1 && bytes[0] == 0x1f && bytes[1] == 0x8b
          ? gzip.decode(bytes)
          : bytes;
      final body = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
      final events = body['events'] as List;
      out.writeAsStringSync(
        events.map((e) => '${jsonEncode(e)}\n').join(),
        mode: FileMode.append,
        flush: true,
      );
      stdout.writeln(
        '${request.uri.path} ${events.length}: '
        '${events.map((e) => (e as Map)['event']).join(' ')}',
      );
      request.response.statusCode = 200;
      request.response.write('{"ok":true}');
    } catch (e) {
      stdout.writeln('bad batch: $e');
      request.response.statusCode = 400;
    }
    await request.response.close();
  }
}
