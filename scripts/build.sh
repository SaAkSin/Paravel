#!/bin/sh
# Builds a program that uses Paravel into the directory bin next to its source.
# Usage: scripts/build.sh examples/Notes/Notes.dpr
# With TARGET=win64 it is a program for Windows. See scripts/fpc.sh.
set -e
if [ $# -ne 1 ] || [ ! -f "$1" ]; then
  echo "Usage: $0 <program.dpr>" >&2
  exit 2
fi
DIR=$(cd "$(dirname "$1")" && pwd)
NAME=$(basename "$1" .dpr)
cd "$(dirname "$0")/.."
. scripts/fpc.sh
UNITS=$ROOT/build/units/$NAME$TARGET
# Free Pascal can crash when some of the old units no longer fit.
rm -rf "$UNITS"
mkdir -p "$UNITS" "$DIR/bin"
# The places in the uses clause count from the directory of the program.
cd "$DIR"
compile "-FU$UNITS" "-o$DIR/bin/$NAME$EXE" "$NAME.dpr"
echo "$DIR/bin/$NAME$EXE"
