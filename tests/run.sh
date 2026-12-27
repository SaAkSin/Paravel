#!/bin/sh
# Builds and runs the tests, and builds the examples.
# Set FPC to the compiler, and FPCFLAGS to extra options for it.
# With TARGET=win64 it only builds the tests and the examples for Windows, to run them there.
set -e
cd "$(dirname "$0")/.."
. scripts/fpc.sh
OUT=build/tests
# Free Pascal can crash when some of the old units no longer fit.
rm -rf "$OUT"
mkdir -p "$OUT/units" "$OUT/work"
# The environment goes before what a test sets.
unset AI_PROVIDER AI_MODEL AI_EFFORT AI_EMBEDDINGS_URL AI_EMBEDDINGS_KEY AI_EMBEDDINGS_MODEL
unset OPENAI_API_KEY ANTHROPIC_API_KEY GEMINI_API_KEY XAI_API_KEY
unset OPENAI_URL ANTHROPIC_URL GEMINI_URL XAI_URL
compile -gl -Cr -Co -FU"$OUT/units" -FE"$OUT" tests/ParavelTests.dpr
if [ "$TARGET" = win64 ]; then
  for NAME in Notes Todos; do
    scripts/build.sh "examples/$NAME/$NAME.dpr"
  done
  echo "On Windows, run $OUT/ParavelTests.exe with the name of an empty directory."
  exit
fi
"$OUT/ParavelTests" "$OUT/work"

# The tests of an example. They must not touch the database of its .env.
SITE=$PWD/$OUT/site
mkdir -p "$SITE"
cp -R examples/Notes/app examples/Notes/database examples/Notes/resources examples/Notes/routes \
  examples/Notes/tests examples/Notes/.env.example "$SITE"
cp "$SITE/.env.example" "$SITE/.env"
FPCFLAGS="$FPCFLAGS -gl" scripts/build.sh "$SITE/tests/NotesTests.dpr"
"$SITE/tests/bin/NotesTests"
[ ! -e "$SITE/database/database.sqlite" ]
grep '^DB_' "$SITE/.env" > "$SITE/.env.testing"
if "$SITE/tests/bin/NotesTests" --filter=Feature --filter=NotesTest > "$SITE/refused.txt"; then
  echo "The tests have used the database of .env." >&2
  exit 1
fi
grep -q 'The tests would delete the database of .env' "$SITE/refused.txt"

# The examples, with databases of their own
export APP_ENV=local
for NAME in Notes Todos; do
  scripts/build.sh "examples/$NAME/$NAME.dpr"
  export "DB_DATABASE=$PWD/$OUT/$NAME.sqlite"
  "examples/$NAME/bin/$NAME" migrate
  "examples/$NAME/bin/$NAME" route:list
done

# A key in the environment goes before .env, so none is written there.
KEYS=$PWD/$OUT/keys
mkdir -p "$KEYS"
: > "$KEYS/.env"
if APP_KEY=elsewhere PARAVEL_BASE_PATH="$KEYS" examples/Notes/bin/Notes key:generate --force > "$OUT/key.txt" 2>&1; then
  echo "A key was written that nothing reads." >&2
  exit 1
fi
grep -q 'APP_KEY comes from the environment' "$OUT/key.txt"
[ ! -s "$KEYS/.env" ]
APP_KEY=elsewhere PARAVEL_BASE_PATH="$KEYS" examples/Notes/bin/Notes key:generate --show | grep -q '^base64:'
PARAVEL_BASE_PATH="$KEYS" examples/Notes/bin/Notes key:generate
grep -q '^APP_KEY=base64:' "$KEYS/.env"

# A short load test, once with a server of its own and once with a limit that nothing can keep
NOTES=examples/Notes/bin/Notes
export "DB_DATABASE=$PWD/$OUT/Notes.sqlite"
"$NOTES" load:test --users=2 --seconds=1 --json > "$OUT/load.json"
grep -q '"passed": true' "$OUT/load.json"
if "$NOTES" load:test --users=1 --seconds=1 --budget=0.01 > "$OUT/load.txt"; then
  echo "The load test has not kept to the budget." >&2
  exit 1
fi
grep -q '^Too much: It costs' "$OUT/load.txt"
# One line for each event, also when it cannot begin
"$NOTES" load:test --users=2 --seconds=1 --json-lines > "$OUT/lines.txt"
[ "$(cut -d '"' -f 4 "$OUT/lines.txt" | tr '\n' ' ')" = "start idle stage stage result " ]
if "$NOTES" load:test --url=https://example.com --json-lines > "$OUT/lines.txt"; then
  echo "The load test has asked another computer." >&2
  exit 1
fi
grep -q '^{"event":"error","message":"example.com is another' "$OUT/lines.txt"
# It works with a copy of the database, and leaves nothing behind.
if grep -aq 'Load test' "$DB_DATABASE" || ls -d examples/Notes/storage/load-test-* 2>/dev/null; then
  echo "The load test has left something behind." >&2
  exit 1
fi
