#!/bin/sh
# Puts the script of Livewire for the browser into src/Paravel.LivewireScript.pas, so that a
# program needs no file for it. The script is dist/livewire.min.js of a release of Livewire:
#   git clone --depth 1 --branch v4.4.13 https://github.com/livewire/livewire
# Usage: scripts/livewire-script.sh livewire/dist/livewire.min.js 4.4.13
set -e
if [ $# -ne 2 ] || [ ! -f "$1" ]; then
  echo "Usage: $0 <livewire.min.js> <version>" >&2
  exit 2
fi
SCRIPT=$(mktemp)
trap 'rm -f "$SCRIPT"' EXIT
# The map for debuggers is not there.
sed '/^\/\/# sourceMappingURL=/d' "$1" > "$SCRIPT"
SUM=$( (sha256sum "$SCRIPT" 2>/dev/null || shasum -a 256 "$SCRIPT") | cut -d ' ' -f 1)
LINES=$(gzip -9nc "$SCRIPT" | base64 | tr -d '\n' | fold -w 90 | awk 'END { print NR }')
cd "$(dirname "$0")/.."
{
  cat <<PAS
{ Made by scripts/livewire-script.sh. Do not edit it.

  This is dist/livewire.min.js of Livewire $2, https://github.com/livewire/livewire,
  compressed with gzip and written as base64. It has these parts, all with the MIT license:

    Livewire, Alpine.js and its plugins   Copyright (c) Caleb Porzio and contributors
    NProgress                             Copyright (c) 2013-2014 Rico Sta. Cruz
    Sortable                              Copyright (c) 2019 All contributors to Sortable
    focus-trap, tabbable                  Copyright (c) 2015-2016 David Clark
    Floating UI                           Copyright (c) 2021-present Floating UI contributors
    Vue reactivity                        Copyright (c) 2018-present, Yuxi (Evan) You
    regenerator-runtime                   Copyright (c) 2014-present, Facebook, Inc.

  Permission is hereby granted, free of charge, to any person obtaining a copy of this
  software and associated documentation files (the "Software"), to deal in the Software
  without restriction, including without limitation the rights to use, copy, modify, merge,
  publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
  to whom the Software is furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all copies or
  substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
  INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
  PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
  FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
  OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
  DEALINGS IN THE SOFTWARE. }
unit Paravel.LivewireScript;

{\$mode delphi}{\$H+}

interface

const
  LivewireVersion = '$2';
  { SHA-256 of the script when it is not compressed }
  LivewireSum = '$SUM';
  LivewireLines: array[0..$((LINES - 1))] of string = (
PAS
  gzip -9nc "$SCRIPT" | base64 | tr -d '\n' | fold -w 90 |
    awk '{ if (NR > 1) print ","; printf "    '\''%s'\''", $0 } END { print ");" }'
  cat <<PAS

implementation

end.
PAS
} > src/Paravel.LivewireScript.pas
echo "src/Paravel.LivewireScript.pas has Livewire $2 now."
