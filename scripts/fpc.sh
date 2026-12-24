# Finds Free Pascal 3.2.4 and defines compile. Source this from the project root.
#
# On macOS the Homebrew package is used by its full path, so that another
# version of Free Pascal can stay the default one. FPC overrides the choice.

ROOT=$PWD
if [ -z "$FPC" ]; then
  FPC=fpc
  for prefix in /opt/homebrew/opt/fpc /usr/local/opt/fpc; do
    if [ -x "$prefix/bin/fpc" ]; then
      FPC_PREFIX=$prefix
      break
    fi
  done
fi

if [ -n "$FPC_PREFIX" ]; then
  case $(uname -m) in
    arm64) FPC="$FPC_PREFIX/bin/ppca64" FPC_CPU=aarch64 ;;
    *) FPC="$FPC_PREFIX/bin/ppcx64" FPC_CPU=x86_64 ;;
  esac
  FPC_VERSION=$("$FPC" -iV)
  FPC_UNITS="$FPC_PREFIX/lib/fpc/$FPC_VERSION/units/$FPC_CPU-darwin"
fi

compile() {
  if [ -n "$FPC_PREFIX" ]; then
    # -n: the global configuration may belong to another version.
    set -- -n "-Fu$FPC_UNITS/rtl" "-Fu$FPC_UNITS/*" "-FD$FPC_PREFIX/bin" \
      "-XR$(xcrun --show-sdk-path)" -WM11.0 "$@"
  fi
  # 4104 and 4105 warn about every concatenation of a literal with text that is not
  # ASCII. All strings are UTF-8 here, so nothing gets lost.
  # shellcheck disable=SC2086
  "$FPC" $FPCFLAGS -Mdelphi -Fcutf8 "-Fu$ROOT/src" "-Fu$ROOT/vendor/lnet" "-Fi$ROOT/vendor/lnet" \
    -O2 -vew -vm4104,4105 "$@"
}
