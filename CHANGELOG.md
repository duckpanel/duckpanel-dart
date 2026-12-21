# Changelog

## 0.1.0 (2026-12-21)

- The Dart core meets Duckpanel contract 1.2. Both packages use the hosted
  endpoint by default and accept a custom HTTP or HTTPS base URL.
- Track events, identify users, set user properties and event lifetimes,
  manage device opt-out and capture errors manually.
- The offline queue journals each event, groups snapshots over 100 ms and
  discards incomplete journal entries during recovery. The SDK sends gzip
  batches and retries failed deliveries.
- `duckpanel_flutter` supports Android, iOS, Linux, macOS and Windows with
  application support storage, background saves and flushes, app and device
  properties, and automatic Flutter and platform error capture.
