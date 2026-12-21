#!/bin/sh
set -eu
cd "$(dirname "$0")/../packages/duckpanel"
dart analyze --fatal-infos
(cd ../duckpanel_flutter && flutter analyze --no-pub)
