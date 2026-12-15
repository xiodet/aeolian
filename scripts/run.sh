#!/bin/bash
# Builds the Debug app and opens it, replacing a running copy.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build.sh

# `open` only focuses a copy that is already running, so the new build would not start.
if pkill -x Aeolian; then
  while pgrep -x Aeolian >/dev/null; do sleep 0.1; done
fi
open build/Build/Products/Debug/Aeolian.app
