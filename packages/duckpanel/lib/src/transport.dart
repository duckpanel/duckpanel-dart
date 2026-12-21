import 'dart:io';
import 'dart:math';

import 'wire.dart';

Duration backoff(int attempts) {
  final base = min(300000, 1000 << min(attempts, 9));
  return Duration(
    milliseconds: (base * (0.8 + Random().nextDouble() * 0.4)).round(),
  );
}

/// A dedicated client lets timeout abort the socket, including during connect.
Future<bool> shouldRetry(
  String endpoint,
  String key,
  List<int> bytes,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  Future<int> post() async {
    final request = await client.postUrl(
      Uri.parse('$endpoint${batchPath(key)}'),
    );
    request.followRedirects = false;
    request.headers.contentType = ContentType.text;
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    return response.statusCode;
  }

  try {
    final status = await post().timeout(timeout);
    return status == 429 || (status >= 500 && status < 600);
  } catch (_) {
    return true;
  } finally {
    client.close(force: true);
  }
}
