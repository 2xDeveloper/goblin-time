#!/bin/bash
# Builds App/Core + App/Sim + App/Net/Pure + one test folder as a Mac command line program and runs it.
# No Xcode project, no simulator.
#   bash tools/headless.sh Tests/HeadlessSoak 3
#   bash tools/headless.sh Tests/HeadlessNet
set -e
cd "$(dirname "$0")/.."
TEST=${1:?usage: tools/headless.sh Tests/FOLDER [arguments]}
shift
BIN="${TMPDIR:-/tmp}/goblintime-$(basename "$TEST")"
FILES=$(find App/Core App/Sim App/Net/Pure "$TEST" -name '*.swift' | sort)
xcrun --sdk macosx swiftc -O -swift-version 5 $FILES -o "$BIN"
"$BIN" "$@"
