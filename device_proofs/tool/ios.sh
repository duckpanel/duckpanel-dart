#!/bin/sh
# Device proofs on an iOS simulator, tapped by the XCUITest target RunnerTests.
# Flutter has no release mode on the simulator, so these are debug builds.
#
#   tool/ios.sh debug   D1, D2: rage clicks and skipped controls
#   tool/ios.sh crash   D4: crash, SIGKILL once the report is saved, next launch
#   tool/ios.sh register <release> [flutter build args]
#                       a build registered with the command line: the registered
#                       name is the $release the app sends. DUCKPANEL is the
#                       duckpanel executable to run.
#
# Needs a booted simulator: SIM=<udid>. Xcode must be selected (DEVELOPER_DIR
# works). Output goes to $OUT (default: a new temp directory).
set -eu
cd "$(dirname "$0")/.."

: "${SIM:?set SIM to a booted simulator udid}"
PORT=${PORT:-8793}
OUT=${OUT:-$(mktemp -d)}
APP=dev.duckpanel.deviceproofs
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

settle() {
  last=-1
  for _ in $(seq 1 18); do
    n=$(wc -l < "$OUT/$1.jsonl")
    [ "$n" = "$last" ] && return
    last=$n
    sleep 5
  done
}

configure() { # build-number extra-args...
  number=$1
  shift
  log "configure build $number $*"
  flutter build ios --simulator --debug --config-only --build-number "$number" \
    "--dart-define=ENDPOINT=http://127.0.0.1:$PORT" "$@" > "$OUT/config-$number.log" 2>&1 ||
    { tail -20 "$OUT/config-$number.log"; exit 1; }
}

uitest() { # test-name
  log "xcodebuild test $1"
  xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug \
    -destination "id=$SIM" -derivedDataPath build/xcode -parallel-testing-enabled NO \
    "-only-testing:RunnerTests/RunnerTests/$1" > "$OUT/$1.log" 2>&1
}

app_pid() {
  xcrun simctl spawn "$SIM" launchctl list | awk -v app="$APP" '$3 ~ app {print $1}' | head -1
}

uptime
case ${1:-} in
  debug)
    xcrun simctl uninstall "$SIM" "$APP" || true
    configure 1
    collector_start debug
    uitest testRageClicks || { tail -30 "$OUT/testRageClicks.log"; exit 1; }
    settle debug
    tool check.dart "$OUT/debug.jsonl" \
      rage pay 'ElevatedButton#pay' -- rage plain OutlinedButton -- \
      none hidden 5 -- none field 5 -- notext secret
    ;;
  crash)
    xcrun simctl uninstall "$SIM" "$APP" || true
    configure 1
    log "run 1: collector down"
    # The UI test creates the marker 2 s after its crash taps; xcodebuild
    # passes TEST_RUNNER_ variables to the test without the prefix.
    rm -f "$OUT/crashed"
    export TEST_RUNNER_DP_MARKER="$OUT/crashed"
    uitest testCrash &
    test=$!
    unset TEST_RUNNER_DP_MARKER
    for _ in $(seq 1 900); do
      [ -e "$OUT/crashed" ] && break
      sleep 1
    done
    [ -e "$OUT/crashed" ] || { log "the crash taps never happened"; exit 1; }
    sleep 1
    pid=$(app_pid)
    kill -9 "$pid"
    log "killed $pid with SIGKILL"
    wait "$test" || true
    configure 2 --dart-define=COMPANY=globex --dart-define=FIRST_RUN=false
    log "run 2: collector up"
    collector_start crash
    uitest testNextLaunch || { tail -30 "$OUT/testNextLaunch.log"; exit 1; }
    settle crash
    tool check.dart "$OUT/crash.jsonl" \
      crash '1.0.0 (1)' '1.0.0 (2)' -- \
      rage pay 'ElevatedButton#pay' -- rage plain OutlinedButton -- notext secret
    ;;
  register)
    : "${DUCKPANEL:?set DUCKPANEL to the duckpanel executable}"
    release=${2:?give the release name to register}
    shift 2
    log "build $*"
    flutter build ios --simulator --debug "--dart-define=ENDPOINT=http://127.0.0.1:$PORT" "$@" \
      > "$OUT/build-register.log" 2>&1 || { tail -20 "$OUT/build-register.log"; exit 1; }
    collector_start register
    # The documented step, as a build script runs it after `flutter build`.
    DUCKPANEL_UPLOAD_TOKEN=local-test DUCKPANEL_URL=http://127.0.0.1:$PORT \
      "$DUCKPANEL" releases new "$release"
    xcrun simctl uninstall "$SIM" "$APP" || true
    xcrun simctl install "$SIM" build/ios/iphonesimulator/Runner.app
    xcrun simctl launch "$SIM" "$APP" > /dev/null
    for _ in $(seq 1 60); do
      [ -s "$OUT/register.jsonl" ] && break
      sleep 2
    done
    settle register
    cat "$OUT/register-collector.log"
    tool check.dart "$OUT/register.jsonl" registered "$OUT/register-releases.txt"
    ;;
  *)
    sed -n 2,13p "$0"
    exit 2
    ;;
esac
