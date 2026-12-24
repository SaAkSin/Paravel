#!/bin/sh
# Builds and runs the tests, and builds the examples.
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

# The examples, with databases of their own
export APP_ENV=local
for NAME in Notes Todos; do
  scripts/build.sh "examples/$NAME/$NAME.dpr"
  export "DB_DATABASE=$PWD/$OUT/$NAME.sqlite"
  "examples/$NAME/bin/$NAME" migrate
  "examples/$NAME/bin/$NAME" route:list
done
