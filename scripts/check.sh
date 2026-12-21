#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

for package in packages/duckpanel packages/duckpanel_flutter; do
  cmp LICENSE "$package/LICENSE"
done
DUCKPANEL_CONTRACT=$(./scripts/contract.sh)
export DUCKPANEL_CONTRACT
(cd packages/duckpanel && dart pub get)
(cd packages/duckpanel_flutter && flutter pub get)
./scripts/format-check.sh
./scripts/lint.sh
./scripts/test.sh
./scripts/audit.sh
./scripts/conformance.sh
