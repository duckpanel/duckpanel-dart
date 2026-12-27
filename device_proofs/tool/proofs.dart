/// Checks for device runs. Each returns lines starting with PASS, FAIL or INFO.
library;

import 'dart:convert';
import 'dart:math';

typedef Json = Map<String, dynamic>;

Json _props(Json e) => (e['props'] as Map).cast<String, dynamic>();

String _line(bool ok, String what) => '${ok ? 'PASS' : 'FAIL'} $what';

List<Json> _taps(List<Json> events, String control) =>
    events
        .where((e) => e['event'] == 'dp_tap' && _props(e)['control'] == control)
        .toList()
      ..sort(
        (a, b) => (_props(a)['t'] as num).compareTo(_props(b)['t'] as num),
      );

/// Splits taps into bursts by C-FRU-1: each within 1,000 ms of the one
/// before and within 30 px of the burst's first.
List<List<Json>> _bursts(List<Json> taps) {
  final bursts = <List<Json>>[];
  for (final tap in taps) {
    final p = _props(tap);
    final current = bursts.isEmpty ? null : bursts.last;
    if (current != null) {
      final first = _props(current.first);
      final last = _props(current.last);
      final dx = (p['x'] as num) - (first['x'] as num);
      final dy = (p['y'] as num) - (first['y'] as num);
      if ((p['t'] as num) - (last['t'] as num) <= 1000 &&
          dx * dx + dy * dy <= 30 * 30) {
        current.add(tap);
        continue;
      }
    }
    bursts.add([tap]);
  }
  return bursts;
}

List<int> burstSizes(List<Json> taps) => [
  for (final b in _bursts(taps)) b.length,
];

/// Rage clicks sent after a burst's second tap (its own can only come from the
/// third on; the burst before it is sent at its first tap), up to and including
/// the next tap of any control (a burst ended by a tap is sent at that tap).
List<Json> _sentFor(List<Json> events, List<Json> burst) {
  final from = burst[burst.length >= 2 ? 1 : 0]['time'] as int;
  final last = burst.last['time'] as int;
  final later = events
      .where((e) => e['event'] == 'dp_tap' && (e['time'] as int) > last)
      .map((e) => e['time'] as int);
  final until = later.isEmpty ? last + 10000 : later.reduce(min);
  return events
      .where(
        (e) =>
            e['event'] == r'$frustration' &&
            (e['time'] as int) > from &&
            (e['time'] as int) <= until,
      )
      .toList();
}

int _thousandths(num v, num size) => (v / size * 1000).round().clamp(0, 1000);

List<String> checkRage(
  List<Json> events,
  String control,
  bool Function(String target) target,
) {
  final out = <String>[];
  final bursts = _bursts(_taps(events, control));
  final rages = bursts.where((b) => b.length >= 3).toList();
  out.add(
    'INFO $control: taps reached the app in bursts of '
    '${[for (final b in bursts) b.length]} (C-FRU-1 on device timing)',
  );
  out.add(_line(rages.length == 1, '$control: one burst of 3 or more taps'));
  if (rages.length != 1) return out;
  final stray = [
    for (final b in bursts.where((b) => b.length < 3)) ..._sentFor(events, b),
  ];
  out.add(
    _line(
      stray.isEmpty,
      '$control: none after bursts of 1–2 taps (got ${stray.length})',
    ),
  );
  final burst = rages.single;
  final sent = _sentFor(events, burst);
  out.add(
    _line(
      sent.length == 1,
      '$control: exactly one \$frustration (got ${sent.length})',
    ),
  );
  if (sent.length != 1) return out;
  final p = _props(sent.single);
  final first = _props(burst.first);
  out.add(
    'INFO $control: \$target ${p[r'$target']}, \$count ${p[r'$count']}, '
    '\$x ${p[r'$x']}, \$y ${p[r'$y']}',
  );
  out.add(_line(p[r'$kind'] == 'rage_click', '$control: \$kind rage_click'));
  out.add(
    _line(target('${p[r'$target']}'), '$control: \$target ${p[r'$target']}'),
  );
  // Two clocks read microseconds apart can disagree on a gap at the limit, so
  // the SDK may have ended the burst there.
  final counts = {min(50, burst.length)};
  for (var i = 1; i < burst.length; i++) {
    final gap =
        (_props(burst[i])['t'] as num) - (_props(burst[i - 1])['t'] as num);
    if (gap >= 998) {
      out.add(
        'INFO $control: gap ${gap.toStringAsFixed(2)} ms at the 1,000 ms limit',
      );
      for (final n in [i, burst.length - i]) {
        if (n >= 3) counts.add(min(50, n));
      }
    }
  }
  out.add(
    _line(
      counts.contains(p[r'$count']),
      '$control: \$count ${p[r'$count']} in ${counts.toList()..sort()} '
      '(taps in the burst by C-FRU-1)',
    ),
  );
  final x = _thousandths(first['x'] as num, first['w'] as num);
  final y = _thousandths(first['y'] as num, first['h'] as num);
  out.add(
    _line(
      ((p[r'$x'] as num) - x).abs() <= 1 && ((p[r'$y'] as num) - y).abs() <= 1,
      '$control: \$x/\$y ${p[r'$x']}/${p[r'$y']} match the first tap $x/$y',
    ),
  );
  return out;
}

/// No rage click after taps on [control]; [taps] guards against taps lost on
/// the way to the app.
List<String> checkNone(List<Json> events, String control, {int taps = 1}) {
  final all = _taps(events, control);
  final bursts = _bursts(all);
  final sent = [for (final b in bursts) ..._sentFor(events, b)];
  return [
    'INFO $control: taps reached the app in bursts of '
        '${[for (final b in bursts) b.length]}',
    _line(
      all.length >= taps,
      '$control: ${all.length} taps reached the app (want $taps)',
    ),
    _line(sent.isEmpty, '$control: no \$frustration (got ${sent.length})'),
  ];
}

List<String> checkNoText(List<Json> events, String text) {
  final hits = events.where((e) => jsonEncode(e).contains(text)).length;
  return [_line(hits == 0, 'no event contains "$text" ($hits do)')];
}

/// The name the build step registered is what the app sends as `$release`.
List<String> checkRegistered(List<Json> events, List<String> registered) {
  if (registered.length != 1) {
    return ['FAIL expected one registered release, got $registered'];
  }
  final name = registered.single;
  final sent = {for (final e in events) _props(e)[r'$release']};
  return [
    _line(
      sent.length == 1 && sent.single == name,
      'registered "$name" is the \$release of all ${events.length} events'
      '${sent.length == 1 && sent.single == name ? '' : ', sent $sent'}',
    ),
  ];
}

/// A report sent at the next launch describes the killed run (C-ERR-6).
List<String> checkCrash(
  List<Json> events, {
  required String release1,
  required String release2,
}) {
  final out = <String>[];
  Json? open(String company) => events
      .where((e) => e['event'] == 'app_open' && _props(e)['company'] == company)
      .firstOrNull;
  final run1 = open('acme');
  final run2 = open('globex');
  out.add(_line(run1 != null && run2 != null, 'both runs\' app_open arrived'));
  if (run1 == null || run2 == null) return out;
  final p1 = _props(run1);
  final p2 = _props(run2);
  out.add(
    _line(
      p1[r'$session_id'] != p2[r'$session_id'],
      'the runs have different sessions',
    ),
  );
  out.add(
    _line(
      p2[r'$release'] == release2,
      'run 2 events carry \$release ${p2[r'$release']}',
    ),
  );
  out.add(
    _line(
      p1[r'$release'] == release1,
      'run 1 events carry \$release ${p1[r'$release']}',
    ),
  );
  out.add(
    _line(
      _same(p2[r'$groups'], {'team': 'blue', 'company': 'globex'}),
      'run 2 \$groups ${p2[r'$groups']} (team kept from the killed run)',
    ),
  );
  out.add(
    _line(p2['plan'] == 'pro', 'run 2 keeps the super property plan=pro'),
  );
  for (final crash in ['sync crash', 'async crash']) {
    final reports = events
        .where(
          (e) =>
              e['event'] == r'$error' &&
              '${_props(e)[r'$error_message']}'.endsWith(': $crash'),
        )
        .toList();
    out.add(
      _line(reports.length == 1, '$crash: one report (got ${reports.length})'),
    );
    if (reports.length != 1) continue;
    final e = reports.single;
    final p = _props(e);
    void want(String key, Object? value) => out.add(
      _line(_same(p[key], value), '$crash: $key ${jsonEncode(p[key])}'),
    );
    want(r'$groups', {'team': 'blue', 'company': 'acme'});
    want(r'$release', release1);
    want(r'$app_version', p1[r'$app_version']);
    want(r'$session_id', p1[r'$session_id']);
    want(r'$screen_name', 'checkout');
    want(r'$handled', false);
    want(r'$mechanism', 'exception');
    want('plan', 'pro');
    out.add(
      _line(
        p[r'$environment'] != null,
        '$crash: \$environment ${p[r'$environment']}',
      ),
    );
    final trail = p[r'$trail'];
    out.add(
      _line(
        trail is List && trail.isNotEmpty,
        '$crash: \$trail has ${trail is List ? trail.length : 0} crumbs',
      ),
    );
    out.add(
      _line(
        (e['time'] as int) < (run2['time'] as int),
        '$crash: time ${e['time']} is before run 2 started ${run2['time']}',
      ),
    );
  }
  return out;
}

/// Frames from a Flutter release (AOT) build: a line, never a column.
List<String> checkAotFrames(List<Json> events) {
  final frames = [
    for (final e in events.where((e) => e['event'] == r'$error'))
      ...(_props(e)[r'$frames'] as List).cast<Map>(),
  ];
  return [
    _line(frames.isNotEmpty, '${frames.length} frames in the reports'),
    _line(frames.every((f) => f['line'] is int), 'every frame has a line'),
    _line(
      frames.every((f) => !f.containsKey('column')),
      'no frame has a column',
    ),
  ];
}

bool _same(Object? a, Object? b) =>
    jsonEncode(_sorted(a)) == jsonEncode(_sorted(b));

Object? _sorted(Object? v) =>
    v is Map ? {for (final k in v.keys.toList()..sort()) k: _sorted(v[k])} : v;
