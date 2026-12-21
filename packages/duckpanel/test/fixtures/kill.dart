import 'dart:io';
import 'package:duckpanel/duckpanel.dart';

void main(List<String> args) {
  DuckpanelClient(
    'secret&?',
    DuckpanelOptions(
      endpoint: args.last,
      storageDirectory: Directory(args.first),
    ),
  ).track('pending');
  print('ready');
  // Keep timers from running until the parent kills this isolate.
  sleep(const Duration(seconds: 20));
}
