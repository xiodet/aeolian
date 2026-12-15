#!/bin/bash
# Generates Aeolian.xcodeproj from project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

# Homebrew's folder is not always in PATH.
export PATH="$PATH:/opt/homebrew/bin"
if ! command -v xcodegen >/dev/null; then
  echo "xcodegen not found. Install it with: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate
