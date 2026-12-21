/// Hosted ingestion base used when no endpoint is configured.
const duckpanelDefaultEndpoint = 'https://ingest.duckpanel.io';

String? resolveEndpoint(Object? value, void Function(String) warn) {
  if (value == null || (value is String && value.trim().isEmpty)) {
    return duckpanelDefaultEndpoint;
  }
  if (value is String && !RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(value)) {
    final uri = Uri.tryParse(value);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.port <= 65535 &&
        !uri.hasQuery &&
        !uri.hasFragment) {
      return value.replaceFirst(RegExp(r'/+$'), '');
    }
  }
  warn(
    'duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment',
  );
  return null;
}
