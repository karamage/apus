#!/bin/sh
# Xcode なし（CommandLineTools だけ）でも Swift Testing を動かす。
# CLT は Testing.framework を標準の検索パスの外に置いているので、場所を教える
set -eu
cd "$(dirname "$0")/.."
DEV="$(xcode-select -p)"
case "$DEV" in
  */CommandLineTools)
    F="$DEV/Library/Developer/Frameworks"
    L="$DEV/Library/Developer/usr/lib"
    exec swift test -Xswiftc -F"$F" -Xlinker -F"$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L" "$@"
    ;;
  *)
    exec swift test "$@"
    ;;
esac
