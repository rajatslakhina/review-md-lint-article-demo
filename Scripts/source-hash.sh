#!/usr/bin/env bash
# Prints one SHA-256 over every file that decides what verify.sh builds, tests and runs
# (not README, docs or screenshots), so a verification log can be tied to a source tree.
set -euo pipefail
cd "$(dirname "$0")/.."
find Package.swift Sources Tests Demo/DemoApp.swift Demo.xcodeproj Scripts REVIEW.md review-house-rules.md \
  -type f ! -name '.DS_Store' ! -name '._*' ! -path '*/xcuserdata/*' \
  | LC_ALL=C sort \
  | while read -r f; do shasum -a 256 "$f"; done \
  | shasum -a 256 | cut -d' ' -f1
