#!/bin/sh
set -eu
cd "$(dirname "$0")/../packages/duckpanel"
deps=$(dart pub deps --no-dev --style=compact)
printf '%s\n' "$deps"
if printf '%s\n' "$deps" | grep -q '^- '; then
  echo 'Runtime dependencies are not allowed.' >&2
  exit 1
fi
(cd ../duckpanel_flutter && flutter pub deps --no-dev --style=compact)
