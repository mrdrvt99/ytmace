#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export THEOS="${THEOS:-$HOME/theos}"
BASE_IPA="${BASE_IPA:-$HOME/Downloads/com.google.ios.youtubemusic-9.51-eeveedecrypter.ipa}"
OUT_IPA="${OUT_IPA:-$HOME/Downloads/YTMACE_dev.ipa}"
DEVICE="${DEVICE:-ipad}"
BUILD_LIMIT="${BUILD_LIMIT:-120}"
DYLIB="$ROOT/.theos/obj/debug/YTMACE.dylib"
LOG="${TMPDIR:-/tmp}/ytmace-build.log"

usage() {
  echo "usage: dev.sh [build|ipa|install] (default: ipa)" >&2
  exit 2
}

MODE="${1:-ipa}"
case "$MODE" in build|ipa|install) ;; *) usage ;; esac

kill_makes() {
  pkill -f "make -j" 2>/dev/null
  pkill -f "internal-library" 2>/dev/null
  pkill -f "make -f Makefile --no-keep-going" 2>/dev/null
  true
}

build_once() {
  rm -f "$DYLIB" "$ROOT/.theos/obj/debug/arm64/YTMACE.dylib"
  (cd "$ROOT" && exec make -j8 >"$LOG" 2>&1) &
  local pid=$!
  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [[ -f "$DYLIB" ]] && grep -q "Signing YTMACE" "$LOG" 2>/dev/null; then
      for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
      kill -0 "$pid" 2>/dev/null && kill_makes
      break
    fi
    if (( waited >= BUILD_LIMIT )); then
      echo "build stuck after ${BUILD_LIMIT}s, killing" >&2
      kill_makes
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid" 2>/dev/null
  if grep -q "error:" "$LOG"; then
    grep "error:" "$LOG" | head -20 >&2
    return 2
  fi
  [[ -f "$DYLIB" ]]
}

kill_makes
start=$(date +%s)
build_once
status=$?
if [[ $status -eq 1 || ( $status -ne 0 && $status -ne 2 ) ]]; then
  echo "retrying build" >&2
  build_once
  status=$?
fi
if [[ $status -ne 0 ]]; then
  echo "build failed, log: $LOG" >&2
  exit 1
fi
echo "built in $(( $(date +%s) - start ))s"
[[ "$MODE" == build ]] && exit 0

bash "$ROOT/Scripts/sideload-repack.sh" "$BASE_IPA" "$DYLIB" "$OUT_IPA" >/dev/null || exit 1
echo "ipa: $OUT_IPA"
[[ "$MODE" == ipa ]] && exit 0

scp -q -o ConnectTimeout=15 "$OUT_IPA" "$DEVICE:/var/mobile/gh.ipa" || { echo "scp failed" >&2; exit 1; }
ssh -o ConnectTimeout=15 "$DEVICE" \
  'killall YouTubeMusic 2>/dev/null; /var/jb/Applications/TrollStoreLite.app/trollstorehelper install /var/mobile/gh.ipa 2>&1 | tail -1' \
  2>/dev/null | grep -q "returning 0" || { echo "install failed" >&2; exit 1; }
echo "installed on $DEVICE in $(( $(date +%s) - start ))s"
