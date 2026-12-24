import 'dart:convert';

const reservedEvents = {
  r'$error',
  r'$timing',
  r'$app_start',
  r'$screen_load',
  r'$web_vitals',
  r'$hang',
  r'$frame_stats',
  r'$network_stats',
};

/// Called by track after merging automatic, super, session and caller properties.
bool validateEvent(
  Object? name,
  Map<String, Object?> props,
  void Function(String) logger,
) {
  final reason = _invalidReason(name, props);
  if (reason == null) return true;
  logger('duckpanel: $reason; event dropped');
  return false;
}

String? _invalidReason(Object? name, Map<String, Object?> props) {
  if (name is! String || name.isEmpty || name.runes.length > 255) {
    return 'event name must contain 1 to 255 characters';
  }
  if (props.length > 255) return 'more than 255 properties';
  try {
    for (final value in props.values) {
      final encoded = jsonEncode(value);
      if (utf8.encode(encoded).length > 8192) {
        return 'property value exceeds 8192 bytes';
      }
      // Count the containers produced by custom toJson methods too.
      if (_tooDeep(jsonDecode(encoded), 3)) {
        return 'property value exceeds depth 3';
      }
    }
  } catch (_) {
    return 'properties cannot be encoded as JSON';
  }
  return null;
}

bool _tooDeep(Object? value, int remaining) {
  final children = switch (value) {
    Map() => value.values,
    List() => value,
    _ => null,
  };
  return children != null &&
      (remaining == 0 ||
          children.any((child) => _tooDeep(child, remaining - 1)));
}
