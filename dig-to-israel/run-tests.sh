#!/usr/bin/env bash
# Runs every spec with the luau CLI and type-checks the modules.
# Usage: ./run-tests.sh [Name]   (LUAU_DIR points at the folder holding luau and luau-analyze)
set -u
shopt -s nullglob
cd "$(dirname "$0")"
bin="${LUAU_DIR:+$LUAU_DIR/}"
status=0
for spec in tests/${1:-*}.spec.luau; do
	"${bin}luau" "$spec" || status=1
done
"${bin}luau-analyze" src/shared/${1:-*}*.lua src/server/${1:-*}*.lua || status=1
exit $status
