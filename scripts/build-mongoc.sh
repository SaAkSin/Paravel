#!/bin/sh
# Builds the C driver of MongoDB for a Linux that has no package of it, such as Amazon Linux 2023.
# Usage: scripts/build-mongoc.sh <directory>
# Run it on the server, or in a container of the same system. It needs a C compiler, make, cmake,
# curl, tar and the headers of OpenSSL. The directory gets the two libraries and their licenses.
set -e
VERSION=2.6.0
SUM=033edc3ee4e05206cb8863e6f4bd249b8366d0568b1ddb0712cff6b714a5ae76

[ -n "$1" ] || { echo "Usage: $0 <directory>" >&2; exit 1; }
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
NAME=mongo-c-driver-$VERSION
curl -fsSL -o "$NAME.tar.gz" \
  "https://github.com/mongodb/mongo-c-driver/releases/download/$VERSION/$NAME.tar.gz"
echo "$SUM  $NAME.tar.gz" | sha256sum -c - >/dev/null || { echo "$NAME has changed." >&2; exit 1; }
tar -xzf "$NAME.tar.gz"
# The libraries need nothing but the system and OpenSSL. They find each other in one directory.
if ! { cmake -S "$NAME" -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$WORK/made" \
  -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_RPATH='$ORIGIN' -DENABLE_SSL=OPENSSL \
  -DENABLE_STATIC=OFF -DENABLE_TESTS=OFF -DENABLE_EXAMPLES=OFF -DENABLE_SASL=OFF \
  -DENABLE_CLIENT_SIDE_ENCRYPTION=OFF -DENABLE_MONGODB_AWS_AUTH=OFF -DENABLE_SNAPPY=OFF \
  -DENABLE_ZSTD=OFF -DENABLE_ZLIB=BUNDLED -DUSE_BUNDLED_UTF8PROC=ON &&
  cmake --build build --parallel 2 && cmake --install build; } >log 2>&1; then
  tail -n 30 log >&2
  exit 1
fi
for LIB in libbson2.so.2 libmongoc2.so.2; do
  # A program that runs keeps the old file.
  cp "made/lib/$LIB" "$OUT/$LIB.new"
  chmod 755 "$OUT/$LIB.new"
  mv "$OUT/$LIB.new" "$OUT/$LIB"
done
cp "$NAME/COPYING" "$OUT/COPYING"
cp "$NAME/THIRD_PARTY_NOTICES" "$OUT/THIRD_PARTY_NOTICES"
echo "$OUT/libmongoc2.so.2"
