# Duckpanel for Flutter

The official Flutter SDK for [duckpanel](https://duckpanel.io), simple and affordable product analytics.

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

The default release is `version (buildNumber)` when both are available.
Use `client.group('company', 'acme')` to attach a company to subsequent
events through `$groups`. Call `client.group('company', null)` to forget it.

## Registering a release

Registering a release tells Duckpanel which commit a build came from and when
it was released. You don't need to change the SDK. It already sends
`version (buildNumber)` as the release.

Flutter has no build hook, so add one line to your build script after
`flutter build` using `duckpanel releases new "<build-name> (<build-number>)"`.

```sh
flutter build apk --release --build-name 1.4.0 --build-number 212
DUCKPANEL_UPLOAD_TOKEN=dp_up_… duckpanel releases new "1.4.0 (212)"
```

Use the same line after `flutter build ipa` or `flutter build appbundle`.
The release name must match what the app sends exactly, with one space before
the opening parenthesis.

Use the values the build used. In `pubspec.yaml`, `version: 1.4.0+212` gives
the build name before the `+` and the build number after it. The flags
`--build-name` and `--build-number` override those values.

Always give a build number. Without a `+` part or a `--build-number` flag,
each platform supplies its own default. For `version: 1.0.0`,
an Android build sent `1.0.0 (1)` and an iOS simulator build sent `1.0.0 (1.0.0)`.

If you pass `release` in `DuckpanelOptions`, the app sends that name instead.
Register that same name.

Get an upload token from **Upload tokens** in the project's **Settings**.
Keep `DUCKPANEL_UPLOAD_TOKEN` in your build secrets. Without it, the command
prints one line, sends nothing and exits with code 0.

The command uses the address from `--url`, then `DUCKPANEL_URL`, then
`https://ingest.duckpanel.io`. If you self-host, set `DUCKPANEL_URL`.

The command reads the commit, branch and repository from Git in the current
folder, then from the CI environment. Use `--commit`, `--branch` and
`--repository` to override them. The command leaves out unknown values.

With an upload token set and the project in Git, the command also sends the
commits since the last registered release. It sends commit IDs, author names
and email addresses, commit times, messages (up to 4,000 characters each)
and the names of changed files. It never sends file contents or diffs.
The server keeps only a hash of each email address. Set
`DUCKPANEL_UPLOAD_COMMITS=false` to skip the commit list. If the command
can't send the list, it prints
`duckpanel releases new: commit list not sent (<reason>)`, still registers
the release and exits with code 0. If CI fetches only the latest commit,
the command sends only that commit. Fetch the full history to send every
commit in the release (`fetch-depth: 0` in GitHub Actions).

The exit codes are:

- `0` when registration succeeds (prints `registered <release>`) or there's
  no token.
- `1` when registration fails. The command prints the reason.
- `2` when the command can't start because the name is missing or an option
  or address is invalid.

Your build script decides whether a failed registration stops the build.
Append `|| true` to carry on regardless. You can register the same name again.

### Getting the command line

The self-contained file needs no Node.
[duckpanel-js releases](https://github.com/duckpanel/duckpanel-js/releases)
will carry one file per platform (macOS Apple silicon and Intel, Linux x64
and arm64 with glibc, Windows x64) and a `SHA256SUMS` file listing the
checksums. Download the file for your platform and `SHA256SUMS`. Check the
download with `shasum -a 256 --ignore-missing -c SHA256SUMS`
(on Linux, `sha256sum --ignore-missing -c SHA256SUMS`), run
`chmod +x <file>` and put the file on your `PATH` as `duckpanel`.

With Node 20 or newer, you can also run:

```sh
npx duckpanel releases new "1.4.0 (212)"
```

Both have the same commands, options and exit codes. See the
[command line README](https://github.com/duckpanel/duckpanel-js/tree/main/packages/cli)
for details.

## Rage clicks

Three or more single-pointer taps within 30 logical pixels of the first,
each at most a second apart, send one `$frustration` event after a second
of inactivity. It includes `$kind` (`rage_click`), the tap count, target,
position in thousandths of the view and current screen when known.
Drags, multi-touch and editable text are excluded. Wrap sensitive content
in `DuckpanelNoFrustration(child: ...)` to exclude a subtree or set
`frustration: false` in `DuckpanelOptions` to disable detection.

Starting at the deepest hit widget, Duckpanel looks for the nearest
widget with a `ValueKey<String>` or a known tap control. It falls back to
the deepest hit widget. The target uses the widget type alone unless its
string key starts with an ASCII letter and contains only ASCII letters,
underscores and hyphens, up to 40 characters total. Digits are excluded.
For example, `ValueKey('checkout_button')` gives
`ElevatedButton#checkout_button`. Use fixed names and keep personal data
out of keys. Text, labels and field values are never read for the target.
Release builds with `--obfuscate` show short generated type names.
Give important controls plain keys so their names remain readable.

## Contract 1.3 capabilities

| Capability | Support | Evidence or scope |
|---|---|---|
| session_start | Yes | Core conformance |
| release_on_events | Yes | Core conformance |
| screen_on_events | Yes | Core conformance |
| groups | Yes | Core conformance |
| rage_click | Yes | Implemented and verified by core and widget tests only. No conformance adapter declares it. |
| dead_click | Cannot | Mobile |
| web_source | N/A | Mobile |
