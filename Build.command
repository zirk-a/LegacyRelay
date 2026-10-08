#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
"$HERE/BuildScripts/Build-Crypto.sh"
case "${1:-all}" in
  sideload|trollstore|both)
    exec "$HERE/BuildScripts/Build-Xcode.sh" "$1"
    ;;
  webkit)
    exec "$HERE/BuildScripts/Build-WebKit.sh"
    ;;
  all)
    "$HERE/BuildScripts/Build-Xcode.sh" both
    "$HERE/BuildScripts/Build-WebKit.sh"
    ;;
  *)
    echo 'Usage: ./Build.command [all|sideload|trollstore|both|webkit]' >&2
    exit 2
    ;;
esac
