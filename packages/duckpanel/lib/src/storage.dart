import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

class Batch {
  Batch(this.id, this.bytes, this.count, {this.attempts = 0});
  final String id;
  final List<int> bytes;
  final int count;
  int attempts;
  int due = 0;
  Json toJson() => {'id': id, 'attempts': attempts};
}

class DeliveryState {
  String? anonymous, distinct;
  bool? choice;
  double? sample;
  Map<String, String> groups = {};
  Json registered = {};
  void discard() {
    queue.clear();
    outbox.clear();
    total = dropped = 0;
  }

  final queue = <Json>[];
  final outbox = <Batch>[];
  int journalSeq = 0;
  int dropped = 0;
  int total = 0;

  void trim(int cap) {
    while (total > cap) {
      final count = outbox.isEmpty ? _removeEvent() : outbox.removeAt(0).count;
      total -= count;
      dropped += count;
    }
  }

  int _removeEvent() {
    queue.removeAt(0);
    return 1;
  }

  Json toJson() => {
    'journal_seq': journalSeq,
    'anonymous': anonymous,
    'distinct': distinct,
    'choice': choice,
    'sample': sample,
    'groups': groups,
    'registered': registered,
    'queue': queue,
    'outbox': outbox,
    'dropped': dropped,
  };
}

/// Commit the manifest last. Frozen bodies are written once and removed
/// only after the manifest no longer references them.
class Storage {
  Storage(Directory? root, String key, this.log) {
    try {
      final home =
          Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      if (root == null && home == null) throw const FileSystemException();
      final base = root ?? Directory('$home/.duckpanel');
      final name = base64Url.encode(utf8.encode(key));
      _dir = Directory('${base.path}/project-$name')
        ..createSync(recursive: true);
    } catch (_) {
      _failed();
    }
  }
  final void Function(String) log;
  Directory? _dir;
  final _stored = <String>{};
  bool _appendDisabled = false;
  bool _warned = false;
  void _failed() {
    if (_warned) return;
    _warned = true;
    log('duckpanel: cannot save state');
  }

  File _file(String name) => File('${_dir!.path}/$name.json');
  void _write(String name, Object data) {
    final path = _file(name).path;
    File('$path.tmp')
      ..writeAsStringSync(jsonEncode(data))
      ..renameSync(path);
  }

  File get _journal => File('${_dir!.path}/state.journal');

  void append(DeliveryState state, Json event) {
    if (_dir == null || _appendDisabled) return;
    try {
      final entry = {'seq': ++state.journalSeq, 'event': event};
      _journal.writeAsStringSync(
        '${jsonEncode(entry)}\n',
        mode: FileMode.append,
      );
    } catch (_) {
      _failed();
    }
  }

  DeliveryState read({int cap = 100000}) {
    final state = _readSnapshot()..trim(cap);
    if (_dir == null) return state;
    try {
      if (_journal.existsSync()) {
        _replay(_journal.readAsBytesSync(), state, cap);
      }
    } on FileSystemException {
      _failed();
    }
    return state;
  }

  void _replay(List<int> bytes, DeliveryState state, int cap) {
    // Split before decoding so a torn UTF-8 character cannot hide earlier lines.
    var start = 0;
    var warned = false;
    while (start < bytes.length) {
      final end = bytes.indexOf(10, start);
      if (end < 0) {
        // A failed snapshot must not leave the next append glued to this tail.
        try {
          final file = _journal.openSync(mode: FileMode.append);
          try {
            file.truncateSync(start);
          } finally {
            file.closeSync();
          }
        } on FileSystemException {
          _appendDisabled = true;
          _failed();
        }
        break;
      }
      try {
        final entry = jsonDecode(utf8.decode(bytes.sublist(start, end)));
        if (entry is! Json) throw const FormatException();
        final seq = entry['seq'];
        final item = entry['event'];
        if (seq is! int ||
            seq < 1 ||
            item is! Json ||
            item['event'] is! String ||
            item['event'] == '' ||
            item['time'] is! int ||
            item['distinct_id'] is! String ||
            item['props'] is! Json ||
            (item.containsKey('ttl_days') && item['ttl_days'] is! int)) {
          throw const FormatException();
        }
        if (seq > state.journalSeq) {
          state.journalSeq = seq;
          state.queue.add(item);
          state.total++;
          state.trim(cap);
        }
      } on FormatException {
        if (!warned) log('duckpanel: unreadable journal entry');
        warned = true;
      }
      start = end + 1;
    }
  }

  DeliveryState _readSnapshot() {
    if (_dir == null) return DeliveryState();
    try {
      final file = _file('state');
      if (!file.existsSync()) return DeliveryState();
      final data = jsonDecode(file.readAsStringSync()) as Json;
      final state = DeliveryState()
        ..journalSeq = (data['journal_seq'] as int?) ?? 0
        ..anonymous = data['anonymous'] as String?
        ..distinct = data['distinct'] as String?
        ..choice = data['choice'] as bool?
        ..registered = (data['registered'] as Json?) ?? {}
        ..dropped = data['dropped'] as int;
      final groups = data['groups'];
      if (groups is Json && groups.values.every((id) => id is String)) {
        state.groups = Map<String, String>.from(groups);
      }
      final sample = data['sample'];
      if (sample is num && sample >= 0 && sample < 1) {
        state.sample = sample.toDouble();
      }
      for (final event in data['queue'] as List) {
        if (event['event'] is! String ||
            event['time'] is! int ||
            event['distinct_id'] is! String ||
            event['props'] is! Json) {
          throw const FormatException();
        }
        state.queue.add(event as Json);
        state.total++;
      }
      for (final item in data['outbox'] as List) {
        final id = item['id'] as String;
        if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(id) || !_stored.add(id)) {
          throw const FormatException();
        }
        final bytes = base64Decode(
          jsonDecode(_file(id).readAsStringSync()) as String,
        );
        final body = jsonDecode(utf8.decode(gzip.decode(bytes)));
        if (body['batch_id'] != id) throw const FormatException();
        final count = (body['events'] as List).length;
        state.outbox.add(
          Batch(id, bytes, count, attempts: item['attempts'] as int),
        );
        state.total += count;
      }
      return state;
    } catch (_) {
      log('duckpanel: corrupt state, starting empty');
      return DeliveryState();
    }
  }

  void save(DeliveryState state) {
    if (_dir == null) return;
    try {
      final live = <String>{};
      for (final b in state.outbox) {
        live.add(b.id);
        if (!_stored.contains(b.id)) {
          _write(b.id, base64Encode(b.bytes));
          _stored.add(b.id);
        }
      }
      _write('state', state);
      // A kill before truncation leaves committed sequences for replay to skip.
      if (_journal.existsSync()) _journal.writeAsBytesSync(const []);
      for (final id in _stored.difference(live)) {
        final file = _file(id);
        if (file.existsSync()) file.deleteSync();
        _stored.remove(id);
      }
    } catch (_) {
      _failed();
    }
  }
}
