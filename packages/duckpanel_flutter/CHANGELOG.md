# Changelog

## 0.2.0 (2026-12-31)

Moves to duckpanel 0.2.0 and contract 1.3. Flutter now detects rage clicks automatically and defaults the release to `version (buildNumber)`, so events from existing apps start carrying a release. The details follow.

- Mark each session’s first event with `$session_start`.
- Include available `$release`, `$update_id` and non-production `$environment` on every event and the current `$screen_name` on ordinary events.
- Manage `$groups` with `group()`.
- Refuse `$group_set` and `$frustration` in `track`. Both `track` and `register` drop `$session_start`, `$groups`, `$referrer_host` and `$utm_*` with a warning.
- Add core rage click detection with `recordClick` and the `frustration` option.
- Flutter defaults the release to `version (buildNumber)` and detects rage clicks automatically. Wrap excluded subtrees in `DuckpanelNoFrustration`.
- Document registering a Flutter release with `duckpanel releases new` after `flutter build`.
- Document what `duckpanel releases new` sends about commits and how to disable the upload with `DUCKPANEL_UPLOAD_COMMITS=false`.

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
