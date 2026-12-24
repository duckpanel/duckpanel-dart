final _id = RegExp(
  r'^(?:[0-9]+|'
  r'[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}|'
  r'(?=.*[0-9])[0-9A-Fa-f]{12,}|'
  r'(?=.*[0-9])[A-Za-z0-9_-]{16,})$',
);

bool idLike(String segment) => _id.hasMatch(segment);

/// For apps that route by path, strips queries and fragments and masks ID-like segments.
String routeName(String route) {
  final end = route.indexOf(RegExp('[?#]'));
  final path = end < 0 ? route : route.substring(0, end);
  if (path.isEmpty) return '/';
  return path.split('/').map((part) => idLike(part) ? '*' : part).join('/');
}
