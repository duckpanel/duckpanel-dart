// Usage: dart run tool/check.dart <events.jsonl> <check> [args] [-- <check> ...]
//   rage <control> <target>     one rage click; target exact, or obf:<Type><#key>
//   none <control> <taps>       no rage click after at least <taps> taps
//   notext <text>               no event contains <text>
//   crash <release1> <release2> reports from the killed run carry that run
//   aot                         release frames: a line, no column
//   registered <releases.txt>   the one registered name is every event's $release
import 'dart:convert';
import 'dart:io';

import 'proofs.dart';

void main(List<String> args) {
  final events = [
    for (final line in File(args.first).readAsLinesSync())
      if (line.trim().isNotEmpty)
        (jsonDecode(line) as Map).cast<String, dynamic>(),
  ];
  final out = <String>[];
  final checks = <List<String>>[[]];
  for (final a in args.skip(1)) {
    a == '--' ? checks.add([]) : checks.last.add(a);
  }
  for (final c in checks.where((c) => c.isNotEmpty)) {
    out.addAll(switch (c) {
      ['rage', final control, final target] => checkRage(
        events,
        control,
        _target(target),
      ),
      ['none', final control, final taps] => checkNone(
        events,
        control,
        taps: int.parse(taps),
      ),
      ['notext', final text] => checkNoText(events, text),
      ['crash', final r1, final r2] => checkCrash(
        events,
        release1: r1,
        release2: r2,
      ),
      ['aot'] => checkAotFrames(events),
      ['registered', final file] => checkRegistered(
        events,
        File(file).readAsLinesSync(),
      ),
      _ => ['FAIL unknown check $c'],
    });
  }
  out.forEach(stdout.writeln);
  exitCode = out.any((l) => l.startsWith('FAIL')) ? 1 : 0;
}

/// `obf:ElevatedButton#pay`: the type name is obfuscated, the key still reads.
bool Function(String) _target(String spec) {
  if (!spec.startsWith('obf:')) return (t) => t == spec;
  final plain = spec.substring(4);
  final hash = plain.indexOf('#');
  final type = hash < 0 ? plain : plain.substring(0, hash);
  final key = hash < 0 ? '' : plain.substring(hash);
  return (t) =>
      t.isNotEmpty &&
      !t.contains(type) &&
      (key.isEmpty
          ? !t.contains('#')
          : t.endsWith(key) && t.length > key.length);
}
