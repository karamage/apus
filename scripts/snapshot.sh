#!/bin/sh
# 見た目のセルフチェック用。アプリを画面ごとに起動して PNG を書き出す。
#   scripts/snapshot.sh <出力先ディレクトリ> <開くフォルダ> <ファイル> [シーン...]
# シーン: welcome editor agent review palette commands inline build working git
set -eu
OUT="$1"; FOLDER="$2"; FILE="$3"; shift 3
BIN="${APUS_BIN:-.build/debug/Apus}"
mkdir -p "$OUT"
for scene in "$@"; do
  if [ "$scene" = welcome ]; then
    APUS_SNAPSHOT="$OUT/$scene.png" APUS_SIZE=1440x900 APUS_DELAY=3.5 "$BIN" >/dev/null 2>&1 &
  else
    APUS_SNAPSHOT="$OUT/$scene.png" APUS_SIZE=1440x900 APUS_OPEN="$FOLDER" APUS_FILES="$FILE" \
      APUS_SCENE="$scene" APUS_DELAY="${APUS_DELAY:-6}" "$BIN" >/dev/null 2>&1 &
  fi
  PID=$!
  # 書き出しの待ち時間（APUS_DELAY）より少し長く待ってから止める
  limit=$(( (${APUS_DELAY:-6} + 15) * 2 ))
  i=0
  while kill -0 $PID 2>/dev/null && [ $i -lt $limit ]; do sleep 0.5; i=$((i+1)); done
  kill $PID 2>/dev/null || true
  echo "$OUT/$scene.png"
done
