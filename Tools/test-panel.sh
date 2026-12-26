#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
xcrun swiftc -swift-version 5 -D COURSE_TEST -whole-module-optimization -O Sources/*.swift Tools/TestPanel.swift -o "$work/TestPanel"
ROUTESIM_TEST_FOLDER="$work/storage" "$work/TestPanel"
