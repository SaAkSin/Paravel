#!/bin/sh
# Builds and runs the tests, and builds the example.
# Set FPC to the compiler, and FPCFLAGS to extra options for it.
set -e
cd "$(dirname "$0")/.."
. scripts/fpc.sh
OUT=build/tests
# Free Pascal can crash when some of the old units no longer fit.
rm -rf "$OUT"
mkdir -p "$OUT/units" "$OUT/work"
compile -gl -Cr -Co -FU"$OUT/units" -FE"$OUT" tests/ParavelTests.dpr
"$OUT/ParavelTests" "$OUT/work"

# The example, with a database of its own
scripts/build.sh examples/Notes/Notes.dpr
export APP_ENV=local "DB_DATABASE=$PWD/$OUT/notes.sqlite"
cd examples/Notes
bin/Notes migrate
bin/Notes route:list
