# Finds Free Pascal 3.2.4 and defines compile. Source this from the project root.
#
# On macOS the Homebrew package is used by its full path, so that another
# version of Free Pascal can stay the default one. FPC overrides the choice.
#
# TARGET=win64 compiles for 64-bit Windows. ARTI_WINDOWS then names the directory that
# scripts/setup-windows.sh of Arti Pascal Studio has made.

ROOT=$PWD
EXE=

# lNet is a repository of its own.
if [ ! -f vendor/arti-lnet/src/lnet.pp ]; then
  git submodule update --init vendor/arti-lnet
fi

if [ "$TARGET" = win64 ]; then
  EXE=.exe
  if [ ! -x "$ARTI_WINDOWS/bin/ppcrossx64" ]; then
    echo "ARTI_WINDOWS has to name the directory of the compiler for Windows." >&2
    exit 1
  fi
elif [ -z "$FPC" ]; then
  FPC=fpc
  for prefix in /opt/homebrew/opt/fpc /usr/local/opt/fpc; do
    if [ -x "$prefix/bin/fpc" ]; then
      FPC_PREFIX=$prefix
      break
    fi
  done
fi

if [ -n "$FPC_PREFIX" ] && [ "$TARGET" != win64 ]; then
  case $(uname -m) in
    arm64) FPC="$FPC_PREFIX/bin/ppca64" FPC_CPU=aarch64 ;;
    *) FPC="$FPC_PREFIX/bin/ppcx64" FPC_CPU=x86_64 ;;
  esac
  FPC_VERSION=$("$FPC" -iV)
  FPC_UNITS="$FPC_PREFIX/lib/fpc/$FPC_VERSION/units/$FPC_CPU-darwin"
fi

compile() {
  if [ "$TARGET" = win64 ]; then
    set -- -n -Twin64 "-Fu$ARTI_WINDOWS/units/rtl" "-Fu$ARTI_WINDOWS/units/*" "$@"
    FPC=$ARTI_WINDOWS/bin/ppcrossx64
  elif [ -n "$FPC_PREFIX" ]; then
    # -n: the global configuration may belong to another version.
    set -- -n "-Fu$FPC_UNITS/rtl" "-Fu$FPC_UNITS/*" "-FD$FPC_PREFIX/bin" \
      "-XR$(xcrun --show-sdk-path)" -WM11.0 "$@"
  fi
  # 4104 and 4105 warn about every concatenation of a literal with text that is not
  # ASCII. All strings are UTF-8 here, so nothing gets lost.
  # shellcheck disable=SC2086
  "$FPC" $FPCFLAGS -Mdelphi -Fcutf8 "-Fu$ROOT/src" "-Fu$ROOT/vendor/arti-lnet/src" "-Fi$ROOT/vendor/arti-lnet/src" \
    -O2 -vew -vm4104,4105 "$@"
}
