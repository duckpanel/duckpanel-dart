# Duckpanel for Flutter

Use Flutter 3.50 or later with Dart 3.14 or later on Android, iOS, Linux,
macOS or Windows. The core requires `dart:io`.

Flutter web: use `@duckpanel/web`.

## Quick start

Install both packages. The core provides `DuckpanelOptions` and the client API.

```sh
flutter pub add duckpanel_flutter
flutter pub add duckpanel
```

The project key is the only required setting. By default, the SDK uses the hosted
endpoint `https://ingest.duckpanel.io` (exported as `duckpanelDefaultEndpoint`).
Pass the key with `--dart-define=PROJECT_KEY=your-key`. Initialize the Flutter
binding before calling the plugins and reuse the returned client.

```dart
import 'package:duckpanel_flutter/duckpanel_flutter.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = await DuckpanelFlutter.init(const String.fromEnvironment('PROJECT_KEY'));
  client.track('app_opened');
  runApp(const MyApp());
}
```

## Self-hosting

Import `package:duckpanel/duckpanel.dart` for `DuckpanelOptions`.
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

## What gets captured

- Events include the platform, OS and OS version. When available, they also
  include the first view's logical size (`$screen`, for example `390x844`),
  the device model on Android, iOS and macOS, and the app's package version.
  Set `appVersion` to override the package version.
- By default, Duckpanel reports errors from `FlutterError.onError` and
  `PlatformDispatcher.instance.onError` as unhandled and calls the previous
  handlers. Set `captureErrors: false` to skip installing both hooks.
  The environment defaults to `development` in debug builds and `production`
  otherwise. Set `environment` to override it.
- The SDK sends the error message exactly as `toString()` returns it. To
  scrub it, set `beforeSend` in `DuckpanelOptions`, edit
  `report[r'$error_message']` in it and return the report, or return null
  to drop the report.

The client stores pending events in the application support directory by
default. When the app is hidden, paused or detached, it saves synchronously
and starts a flush without waiting for the network. Resuming after more
than 30 idle minutes starts a new session. Await `client.close()` when
finished to remove the lifecycle listener and restore the error handlers.
