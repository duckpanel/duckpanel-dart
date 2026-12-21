import 'dart:math';

const maxTtlDays = 3650;
const _warning =
    'duckpanel: ttl must be { months, weeks, days } in whole numbers, adding up to 1 to 3650 days; ignored';

Map<String, int>? validTtl(
  Object? value,
  int now,
  void Function(String) logger,
) {
  if (value == null) return null;
  final parts = _parts(value);
  if (parts != null) {
    final days = ttlDays(parts, now);
    if (days >= 1 && days <= maxTtlDays) return parts;
  }
  logger(_warning);
  return null;
}

Map<String, int>? _parts(Object value) {
  if (value is! Map || value.isEmpty) return null;
  final result = <String, int>{};
  for (final entry in value.entries) {
    final key = entry.key;
    final n = entry.value;
    if (key is! String || !const {'months', 'weeks', 'days'}.contains(key)) {
      return null;
    }
    if (n is! num || !n.isFinite || n < 0 || n > maxTtlDays || n != n.toInt()) {
      return null;
    }
    result[key] = n.toInt();
  }
  return result;
}

/// Count UTC dates, clamping only once after the full month jump.
int ttlDays(Map<String, int> ttl, int time) {
  final date = DateTime.fromMillisecondsSinceEpoch(time, isUtc: true);
  final start = DateTime.utc(date.year, date.month, date.day);
  final month = date.month + (ttl['months'] ?? 0);
  final last = DateTime.utc(date.year, month + 1, 0);
  final end = DateTime.utc(date.year, month, min(date.day, last.day));
  return end.difference(start).inDays +
      7 * (ttl['weeks'] ?? 0) +
      (ttl['days'] ?? 0);
}

int eventTtlDays(Map<String, int> ttl, int time) =>
    ttlDays(ttl, time).clamp(1, maxTtlDays);
