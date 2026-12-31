# Duckpanel for Dart and Flutter

The official Dart and Flutter SDK for [duckpanel](https://duckpanel.io), simple and affordable product analytics.

## Quick start

For Flutter apps, run `flutter pub add duckpanel_flutter` and `flutter pub add duckpanel`,
then follow the [Flutter setup guide](packages/duckpanel_flutter/README.md)
for initialization, lifecycle handling and automatic error capture.
To link a build to its commit, see
[Registering a release](packages/duckpanel_flutter/README.md#registering-a-release).
For Flutter web, use `@duckpanel/web`.

### Dart

The core runs on Dart 3.8 or later with `dart:io`. It has no runtime package dependencies.

```sh
dart pub add duckpanel
```

The project key is the only required setting. By default, the SDK uses the hosted
endpoint `https://ingest.duckpanel.io` (exported as `duckpanelDefaultEndpoint`).
This example reads the key from the `PROJECT_KEY` compile-time declaration.

```dart
import 'package:duckpanel/duckpanel.dart';

Future<void> main() async {
  final client = Duckpanel.init(const String.fromEnvironment('PROJECT_KEY'));
  try {
    client.track('search', properties: {'results': 4}, ttl: {'days': 2});
    await client.flush();
  } finally {
    await client.close();
  }
}
```

Events are batched automatically. Await `flush()` to wait for a send attempt
and `close()` on shutdown.

## Self-hosting

Pass the following second argument to `init` to read a
compile-time declaration. The SDK never reads the environment implicitly.

```dart
const DuckpanelOptions(
  endpoint: String.fromEnvironment('DUCKPANEL_ENDPOINT'),
)
```

An omitted, null, empty or whitespace-only endpoint uses the hosted default.
Otherwise, supply an absolute HTTP or HTTPS URL without a query or fragment.
The SDK removes trailing slashes and keeps any path prefix. For example,
a base ending in `/analytics/` sends batches to `/analytics/v1/batch?key=…`.

An invalid endpoint leaves the client uninitialised. It ignores calls and
sends nothing, with no fallback to the hosted default. You can initialise
again with a valid endpoint. The warning is exactly:

```text
duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment
```

## Offline storage

Pending events persist in `$HOME/.duckpanel` by
default. Set `storageDirectory` to choose another directory.

The SDK appends each queued event to a journal before returning. Events
queued within 100 ms share a single full snapshot. Identity and consent
changes, batch updates, `flush()` and `close()` still save immediately.

A hard process kill loses no completed writes. On restart, the SDK replays
only events newer than the last snapshot. The SDK does not call `fsync`,
so a power cut may lose about 100 ms of events. The exact window depends
on when the operating system writes to disk.

## Identify

Use the client returned by init throughout the session.

```dart
client.identify('account-42');
client.setUserProperties({'plan': 'basic'});
client.reset(); // On sign-out
```

## Opt-out

```dart
client.optOut();
final optedOut = client.hasOptedOut();
client.optIn(); // When the user opts back in
```

The choice persists across restarts. Set `optOutByDefault: true` to wait
for consent before collecting events.

## Lifetime

Use whole, nonnegative `months`, `weeks` and `days` totalling 1–3650 days.
Months follow the UTC calendar. Set a default with `DuckpanelOptions(ttl: {'months': 1})`.
The shorter of the init and event lifetimes wins, so the search event above
still has a two-day lifetime with that default. A lifetime can only shorten
project retention.

## Custom timings

Use the same name to start and finish a timer. The SDK records elapsed
milliseconds and any properties you pass to `timeEnd`.

```dart
client.time('checkout');
try {
  await checkout();
} finally {
  client.timeEnd('checkout', properties: {'items': 3});
}
```

## Screens

Call `screen` when the visible screen changes. Error reports include the
current name as `$screen_name`. For path-based routes, `routeName` removes
queries and fragments and masks ID-like segments.

```dart
client.screen('Checkout');
client.screen(routeName('/orders/42?tab=details')); // /orders/*
```

## Performance options

The Dart core measures nothing automatically. For platform integrations,
set `DuckpanelOptions.performance` to a `PerformanceOptions` instance to
control `appStart`, `screenLoad`, `hangs`, `frames` and `network`. All five
default to true. Set `performanceSampleRate` from 0 to 1 (default 1) to
sample automatic measurements. Custom timings are independent of sampling.

## Error capture

The Dart core is a device client. The server profile’s `$server` fallback for
errors without a user ID does not apply here.

The core supports manual capture. Pass the original stack trace from the catch block.

```dart
try {
  await loadResults();
} catch (error, stack) {
  client.captureError(error, stack, context: {'operation': 'search'});
  rethrow;
}
```

The SDK sends the error message exactly as `error.toString()` returns it.
To scrub it, set `beforeSend` in `DuckpanelOptions`, edit
`report[r'$error_message']` in it and return the report, or return null to
drop the report.

## Conformance

The Dart core meets Duckpanel contract 1.3. See the [report](docs/conformance/contract-1.3.txt)
for platform skips. Run the core and Flutter checks with Flutter 3.50 or later installed.

```sh
cd duckpanel-dart && ./scripts/check.sh
```
