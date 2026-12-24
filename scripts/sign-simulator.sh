#!/bin/sh
# Signs a built simulator app with a development certificate. Xcode signs simulator builds without
# a team, and iOS then ignores the settings of the app's widgets.
# Usage: scripts/sign-simulator.sh <path to Matboard.app> <signing identity>
set -eu
app=$1
identity=$2
for item in "$app"/PlugIns/*.appex/*.dylib "$app"/PlugIns/*.xctest "$app"/PlugIns/*.appex "$app"/*.dylib "$app"; do
  [ -e "$item" ] || continue
  codesign --force --sign "$identity" --generate-entitlement-der \
    --preserve-metadata=entitlements,identifier "$item"
done
if codesign -dv "$app" 2>&1 | grep -q 'TeamIdentifier=not set'; then
  echo "$identity has no team, so widget settings will not work." >&2
  exit 1
fi
