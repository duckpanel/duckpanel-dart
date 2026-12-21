#!/bin/sh
set -eu
cd "$(dirname "$0")/../packages/duckpanel"
dart format --output=none --set-exit-if-changed . ../duckpanel_flutter
