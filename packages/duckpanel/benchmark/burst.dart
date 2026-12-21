import 'dart:convert';
import 'dart:io';

import 'package:duckpanel/duckpanel.dart';

final class _Files extends IOOverrides {}

// Only wrap the temporary manifest. Count successful atomic replacements.
class _Manifest implements File {
  _Manifest(this.file, this.saved);
  final File file;
  final void Function() saved;

  @override
  File writeAsStringSync(
    String contents, {
    mode = FileMode.write,
    encoding = utf8,
    bool flush = false,
  }) {
    file.writeAsStringSync(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
    return this;
  }

  @override
  File renameSync(String path) {
    final result = file.renameSync(path);
    saved();
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('burst-');
  try {
    var writes = 0;
    final open = (IOOverrides.current ?? _Files()).createFile;
    await IOOverrides.runZoned(
      () async {
        final client = DuckpanelClient(
          'benchmark',
          DuckpanelOptions(
            endpoint: 'http://127.0.0.1:0',
            storageDirectory: root,
            flushAt: 500,
          ),
        );
        try {
          if (writes != 1) throw StateError('Expected one initial snapshot');
          writes = 0;
          var withSnapshot = 0;
          final timer = Stopwatch()..start();
          for (var i = 0; i < 5000; i++) {
            final before = writes;
            client.track('burst');
            if (writes > before) withSnapshot++;
          }
          timer.stop();
          stdout.writeln(
            '5000 tracks: ${timer.elapsedMicroseconds} us, '
            '$writes full state writes, $withSnapshot calls with a snapshot',
          );
        } finally {
          await client.close();
        }
      },
      createFile: (path) {
        final file = open(path);
        return path.endsWith('/state.json.tmp')
            ? _Manifest(file, () => writes++)
            : file;
      },
    );
  } finally {
    root.deleteSync(recursive: true);
  }
}
