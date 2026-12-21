import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/src/ttl.dart';

void main(List<String> args) {
  final cases = jsonDecode(File(args.single).readAsStringSync()) as List;
  // March in Auckland, February in UTC.
  final boundary = DateTime.parse('2026-03-01T01:00:00+13:00');
  stdout.write(
    jsonEncode([
      for (final c in cases)
        ttlDays(Map<String, int>.from(c['ttl']), c['time_ms']),
      ttlDays({'months': 1}, boundary.millisecondsSinceEpoch),
    ]),
  );
}
