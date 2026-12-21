import 'dart:convert';
import 'dart:io';

File stateFile(Directory dir) => dir
    .listSync(recursive: true)
    .whereType<File>()
    .firstWhere((file) => file.uri.pathSegments.last == 'state.json');

File journalFile(File state) => File('${state.parent.path}/state.journal');

List pendingEvents(File state) {
  final snapshot = jsonDecode(state.readAsStringSync()) as Map;
  final queue = snapshot['queue'] as List;
  final journal = journalFile(state);
  if (journal.existsSync()) {
    for (final line in journal.readAsLinesSync()) {
      final entry = jsonDecode(line) as Map;
      if (entry['seq'] > snapshot['journal_seq']) queue.add(entry['event']);
    }
  }
  return queue;
}
