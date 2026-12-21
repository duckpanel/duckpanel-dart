#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
contract=${DUCKPANEL_CONTRACT:-$(./scripts/contract.sh)}

mkdir -p .cache
(cd packages/duckpanel && dart compile exe conformance/adapter.dart -o ../../.cache/adapter)
exec node "$contract/dist/cli.js" --adapter ./.cache/adapter
