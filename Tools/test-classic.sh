#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 -D COURSE_TEST -warnings-as-errors Sources/*.swift Tools/TestClassic.swift -o "$work/TestClassic"
ROUTESIM_TEST_FOLDER="$work" "$work/TestClassic" "$@"
