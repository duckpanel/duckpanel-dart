import 'dart:convert';

import 'sdk.dart';

String batchPath(String projectKey) =>
    Uri(path: '/v1/batch', queryParameters: {'key': projectKey}).toString();

Map<String, Object?> wireEvent({
  required String event,
  required int time,
  required String distinctId,
  required Map<String, Object?> props,
  int? ttlDays,
}) => {
  'event': event,
  'time': time,
  'distinct_id': distinctId,
  'props': props,
  'ttl_days': ?ttlDays,
};

/// The queue supplies a fresh UUID and 1–500 events for each frozen body.
String batchBody({
  required String batchId,
  required List<Map<String, Object?>> events,
  int dropped = 0,
}) => jsonEncode({
  'batch_id': batchId,
  'sdk': {
    'name': sdkName,
    'version': sdkVersion,
    if (dropped > 0) 'dropped': dropped,
  },
  'events': events,
});
