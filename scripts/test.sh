#!/bin/sh
set -eu
cd "$(dirname "$0")/../packages/duckpanel"
dart test
(cd ../duckpanel_flutter && flutter test --no-pub)
