#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
mkdir -p Verification
xcrun swiftc -swift-version 5 -D COURSE_TEST Sources/*.swift Tools/TestManual.swift -o "$work/TestManual"
ROUTESIM_TEST_FOLDER="$work/storage" "$work/TestManual"
