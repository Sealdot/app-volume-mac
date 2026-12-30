#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/run-checks.sh
build=.build/checks
# Compile the actual UI and policy controller with in-memory audio and login doubles.
swiftc -Onone -whole-module-optimization -I "$build" -L "$build" -lVolumeGuardCore \
  Sources/VolumeGuard/{SettingsWindowController,AdditionalSettingsViews,StatusMenuController,ProtectionController,OnboardingWindowController}.swift \
  Tests/SettingsChecks/main.swift -o "$build/SettingsChecks"
if ! "$build/SettingsChecks" -NSConstraintBasedLayoutVisualizeMutuallyExclusiveConstraints NO 2>"$build/layout.log"; then
  cat "$build/layout.log" >&2
  exit 1
fi
cat "$build/layout.log" >&2
if grep -Eiq 'unable to simultaneously satisfy|unsatisfiable|conflicting constraints|will attempt to recover' "$build/layout.log"; then
  exit 1
fi
