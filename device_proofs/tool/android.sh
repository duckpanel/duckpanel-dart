#!/bin/sh
# Device proofs on an Android emulator with real `adb shell input tap`.
#
#   tool/android.sh debug      D1, D2: rage clicks and skipped controls (debug build)
#   tool/android.sh crash      D4, D5: crash, kill, next launch (release builds 1 and 2),
#                              plus release-mode targets without obfuscation
#   tool/android.sh obfuscated D3: release-mode targets with --obfuscate
#   tool/android.sh register <release> [flutter build args]
#                              a release build registered with the command line:
#                              the registered name is the $release the app sends.
#                              DUCKPANEL is the duckpanel executable to run.
#
# Needs a booted emulator. Set ANDROID_SERIAL to choose it and ANDROID_ADB_SERVER_PORT
# for a private adb server. Output goes to $OUT (default: a new temp directory).
set -eu
cd "$(dirname "$0")/.."

PORT=${PORT:-8792}
OUT=${OUT:-$(mktemp -d)}
APP=dev.duckpanel.deviceproofs
# The app reaches the collector through `adb reverse`, so it only ever sends to loopback.
ENDPOINT=http://127.0.0.1:$PORT
adb=${ADB:-adb}
COLLECTOR=

log() { echo "== $*"; }

# The tools need no packages; running them outside the app's package skips its
# native asset hooks.
printf '{"configVersion":2,"packages":[]}' > "$OUT/no-packages.json"
tool() { dart --packages="$OUT/no-packages.json" "tool/$@"; }

collector_start() {
  : > "$OUT/$1.jsonl"
  : > "$OUT/$1-releases.txt"
  # Not through tool(): $! must be the collector itself so it can be stopped.
  dart --packages="$OUT/no-packages.json" tool/collector.dart "$PORT" "$OUT/$1.jsonl" \
    "$OUT/$1-releases.txt" > "$OUT/$1-collector.log" 2>&1 &
  COLLECTOR=$!
  until grep -q listening "$OUT/$1-collector.log"; do
    kill -0 "$COLLECTOR" 2> /dev/null || { cat "$OUT/$1-collector.log"; exit 1; }
    sleep 1
  done
}

collector_stop() {
  [ -n "$COLLECTOR" ] && kill "$COLLECTOR" 2> /dev/null || true
  COLLECTOR=
}
trap collector_stop EXIT

# Waits until no new events arrive for 5 s (at most 90 s).
settle() {
  last=-1
  for _ in $(seq 1 18); do
    n=$(wc -l < "$OUT/$1.jsonl")
    [ "$n" = "$last" ] && return
    last=$n
    sleep 5
  done
}

build() { # mode build-number extra-args...
  mode=$1 number=$2
  shift 2
  log "build $mode $number $*"
  flutter build apk "--$mode" --build-number "$number" \
    "--dart-define=ENDPOINT=$ENDPOINT" "$@" > "$OUT/build-$mode-$number.log" 2>&1 ||
    { tail -20 "$OUT/build-$mode-$number.log"; exit 1; }
  cp "build/app/outputs/flutter-apk/app-$mode.apk" "$OUT/app-$mode-$number.apk"
}

launch() {
  $adb reverse "tcp:$PORT" "tcp:$PORT" > /dev/null
  $adb logcat -c
  $adb shell am start -W -n "$APP/.MainActivity" > /dev/null
  for _ in $(seq 1 60); do
    [ "$($adb logcat -d -s flutter:I | grep -c DPRECT)" -ge 6 ] && break
    sleep 1
  done
  $adb logcat -d -s flutter:I | grep DPRECT | sed 's/.*DPRECT //' > "$OUT/rects.txt"
  cat "$OUT/rects.txt"
}

center() { grep "^$1 " "$OUT/rects.txt" | cut -d' ' -f2-; }

# One adb shell call per burst. Each `input` starts its own process, which can
# take over a second on a loaded machine, so fast taps start overlapped 250 ms
# apart; the app logs the times it really saw. Overlapping taps can merge, so
# checks that nothing is sent pass a pause (0 too) and tap one after another.
taps() { # control count [pause]
  xy=$(center "$1")
  if [ -n "${3:-}" ]; then
    $adb shell "for i in \$(seq 1 $2); do input tap $xy; sleep $3; done"
  else
    $adb shell "for i in \$(seq 1 $2); do input tap $xy & sleep 0.25; done; wait"
  fi
  sleep 4
}

kill_app() {
  pid=$($adb shell pidof "$APP" | tr -d '\r')
  if $adb shell kill -9 "$pid" 2> /dev/null && ! $adb shell pidof "$APP" > /dev/null; then
    log "killed $pid with SIGKILL"
  else
    $adb shell am force-stop "$APP"
    log "SIGKILL not allowed; stopped with am force-stop"
  fi
}

uptime
case ${1:-} in
  debug)
    build debug 1
    $adb uninstall "$APP" > /dev/null 2>&1 || true
    $adb install "$OUT/app-debug-1.apk" > /dev/null
    collector_start debug
    launch
    taps pay 5
    taps plain 5
    taps hidden 5 0
    taps pay 3 1.3
    taps field 5 0
    settle debug
    tool check.dart "$OUT/debug.jsonl" \
      rage pay 'ElevatedButton#pay' -- rage plain OutlinedButton -- \
      none hidden 5 -- none field 5 -- notext secret
    ;;
  crash)
    build release 1
    build release 2 --dart-define=COMPANY=globex --dart-define=FIRST_RUN=false
    # Root adbd (emulator images allow it) so the kill can be a real SIGKILL.
    $adb root > /dev/null 2>&1 && sleep 3 && $adb wait-for-device || true
    $adb uninstall "$APP" > /dev/null 2>&1 || true
    $adb install "$OUT/app-release-1.apk" > /dev/null
    log "run 1: collector down"
    launch
    $adb shell "input tap $(center crash_sync); input tap $(center crash_async)"
    sleep 1
    kill_app
    $adb install -r "$OUT/app-release-2.apk" > /dev/null
    log "run 2: collector up"
    collector_start crash
    launch
    taps pay 5
    taps plain 5
    settle crash
    tool check.dart "$OUT/crash.jsonl" \
      crash '1.0.0 (1)' '1.0.0 (2)' -- aot -- \
      rage pay 'ElevatedButton#pay' -- rage plain OutlinedButton -- notext secret
    ;;
  obfuscated)
    build release 3 --obfuscate --split-debug-info=build/symbols
    $adb install -r "$OUT/app-release-3.apk" > /dev/null
    collector_start obfuscated
    launch
    taps pay 5
    taps plain 5
    settle obfuscated
    tool check.dart "$OUT/obfuscated.jsonl" \
      rage pay obf:ElevatedButton#pay -- rage plain obf:OutlinedButton -- notext secret
    ;;
  register)
    : "${DUCKPANEL:?set DUCKPANEL to the duckpanel executable}"
    release=${2:?give the release name to register}
    shift 2
    log "build release $*"
    flutter build apk --release "--dart-define=ENDPOINT=$ENDPOINT" "$@" \
      > "$OUT/build-register.log" 2>&1 || { tail -20 "$OUT/build-register.log"; exit 1; }
    collector_start register
    # The documented step, as a build script runs it after `flutter build`.
    DUCKPANEL_UPLOAD_TOKEN=local-test DUCKPANEL_URL=http://127.0.0.1:$PORT \
      "$DUCKPANEL" releases new "$release"
    $adb uninstall "$APP" > /dev/null 2>&1 || true
    $adb install build/app/outputs/flutter-apk/app-release.apk > /dev/null
    launch
    settle register
    cat "$OUT/register-collector.log"
    tool check.dart "$OUT/register.jsonl" registered "$OUT/register-releases.txt"
    ;;
  *)
    sed -n 2,15p "$0"
    exit 2
    ;;
esac
