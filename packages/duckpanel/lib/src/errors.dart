import 'dart:convert';
import 'storage.dart';

class _Window {
  final times = <int>[];
  int repeats = 0;
}

class ErrorLimiter {
  final _windows = <String, _Window>{};
  Iterable<String> get keys => _windows.keys;

  /// Removing and reinserting keeps even suppressed keys in recency order.
  int? admit(String key, int now) {
    final state = _windows.remove(key) ?? _Window();
    final cutoff = now - 60000;
    if (_windows.length >= 1000) {
      _windows.removeWhere((_, w) => w.times.last <= cutoff);
      if (_windows.length >= 1000) _windows.remove(_windows.keys.first);
    }
    _windows[key] = state;
    state.times.removeWhere((t) => t <= cutoff);
    if (state.times.length >= 5) {
      state.repeats++;
      return null;
    }
    state.times.add(now);
    final count = state.repeats;
    state.repeats = 0;
    return count;
  }
}

String _cut(String value, [int limit = 1024]) {
  final bytes = utf8.encode(value);
  var end = bytes.length;
  if (end > limit) {
    end = limit;
    while (bytes[end] & 0xc0 == 0x80) {
      end--;
    }
  }
  return utf8.decoder.convert(bytes, 0, end);
}

final _frame = RegExp(r'^#\d+\s+(.+?)\s+\((.+?)(?::(\d+)(?::(\d+))?)?\)$');
List<Json> parseFrames(StackTrace stack) {
  final result = <Json>[];
  for (final line in const LineSplitter().convert(stack.toString())) {
    final m = _frame.firstMatch(line);
    if (m == null) continue;
    final file = m[2]!;
    final column = int.tryParse(m[4] ?? '');
    result.add({
      'function': _cut(m[1]!),
      'file': _cut(file),
      if (m[3] != null) 'line': int.parse(m[3]!),
      if (column != null && column > 0) 'column': column - 1,
      'in_app':
          !file.startsWith('dart:') && !file.startsWith('package:flutter/'),
    });
    if (result.length == 100) break;
  }
  return result;
}

int _size(Object value) => utf8.encode(jsonEncode(value)).length;

Json normalizeReport(Json edited) {
  final p = jsonDecode(jsonEncode(edited)) as Json;
  for (final k in [
    r'$error_type',
    r'$environment',
    r'$release',
    r'$debug_id',
    r'$update_id',
  ]) {
    if (p.containsKey(k)) p[k] = _cut(p[k] as String);
  }
  p[r'$error_message'] = _cut(p[r'$error_message'] as String, 8192);
  final frames = (p[r'$frames'] as List).cast<Json>().take(100).toList();
  for (final f in frames) {
    for (final k in ['file', 'function']) {
      if (f[k] != null) f[k] = _cut(f[k] as String);
    }
  }
  p[r'$frames'] = frames;
  final trail = (p[r'$trail'] as List).cast<Json>();
  p[r'$trail'] = trail.reversed
      .take(100)
      .where((c) {
        if (_size(c) > 2048) c.remove('data');
        return _size(c) <= 2048;
      })
      .toList()
      .reversed
      .toList();
  if (p[r'$context'] is! Map) p.remove(r'$context');
  return p;
}

String fingerprint(Json p) {
  final frames = p[r'$frames'] as List<Json>;
  final top = frames.where((f) => f['in_app'] == true).firstOrNull;
  return jsonEncode([
    p[r'$error_type'],
    p[r'$error_message'],
    top?['function'],
    top?['file'],
    top?['line'],
  ]);
}

Json fitReport(Json report, Json automatic, Json registered) {
  final p = {...automatic, ...report};
  final merged = {...registered, ...p};
  if (merged.length <= 255 && _size(merged) <= 65536) return merged;
  // Subtract each removed item's encoded size and its separating comma.
  var size = _size(p);
  for (final key in [r'$trail', r'$frames']) {
    final items = p[key] as List;
    while (size > 65536 && items.isNotEmpty) {
      final removed = items.removeAt(key == r'$trail' ? 0 : items.length - 1);
      size -= _size(removed) + (items.isEmpty ? 0 : 1);
    }
  }
  if (size > 65536) p.remove(r'$context');
  if (p.length > 255 || _size(p) > 65536) throw FormatException();
  return p;
}
