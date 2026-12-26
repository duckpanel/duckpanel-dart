# Device proofs

A fixture app and tools that check `duckpanel_flutter` on a real Android emulator and iOS simulator, with real
taps. Nothing here ships; it is outside `scripts/check.sh`.

- `lib/main.dart`: one screen of controls (a keyed button whose label is `secret`, an unkeyed button, a text
  field, a button under `DuckpanelNoFrustration`, and two buttons that throw). Each tap is logged as a `dp_tap`
  event, so the checker can apply the rage click rule to the timing the device really saw.
- `tool/collector.dart`: receives batches on `127.0.0.1:<port>` and writes one event per line.
- `tool/check.dart`: prints PASS or FAIL per check (`dart run tool/check.dart` for the list).
- `tool/android.sh`, `tool/ios.sh`: build, install, tap and check (see each script's header).

Host tests for the checker: `flutter test`.
