#!/bin/bash
set -eu
# Mixed Command Line Tools installations can declare SwiftBridging twice.
# Hide only the obsolete duplicate for this build, leaving the SDK untouched.
includes="$(xcode-select -p)/usr/include/swift"
if grep -qs '^module SwiftBridging ' "$includes/bridging.modulemap" &&
   grep -qs '^module SwiftBridging ' "$includes/module.modulemap"; then
  overlay="$(mktemp -d /private/tmp/latex-desk-swift.XXXXXX)"
  trap 'rm -rf "$overlay"' EXIT
  touch "$overlay/empty"
  printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/empty"}]}' "$includes" "$overlay" > "$overlay/map.json"
  xcrun swiftc -vfsoverlay "$overlay/map.json" -Xcc -ivfsoverlay -Xcc "$overlay/map.json" "$@"
else
  exec xcrun swiftc "$@"
fi
