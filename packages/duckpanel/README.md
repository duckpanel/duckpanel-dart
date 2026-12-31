# Duckpanel for Dart

The official Dart SDK for [duckpanel](https://duckpanel.io), simple and affordable product analytics.

## Quick start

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

## Event properties

- The first event of each session carries `$session_start`.
- Every event includes available `$release` and `$update_id` fields and a non-production `$environment` when applicable.
- Ordinary events include the current `$screen_name` when known.

## Groups

`client.group('company', 'acme', properties: {'plan': 'pro'})` remembers the
account across launches and updates its properties. Omit `properties` to
just associate the account with subsequent ordinary events and errors.

You can remember up to five types. Use 1–40 lowercase ASCII letters, digits
or underscores for the type and 1–255 Unicode characters for the ID.
`client.group('company', null)` forgets one type. `client.reset()` forgets all.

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
