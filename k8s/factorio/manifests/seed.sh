#!/bin/sh
# Factorio initContainer 스크립트 (busybox ash — POSIX sh 만 쓴다).
#
# 1. git 의 server-settings.json 을 PVC 로 덮어쓴다.
# 2. 표시 파일 saves/.restore 가 있으면 처리하고 지운다 (README "운영" 참고).
#      세이브 이름 → 그 파일을 touch — 서버는 가장 최근에 바뀐 세이브를 읽는다
#      NEW        → 세이브를 saves-archive/<시각>/ 로 옮김 — 서버가 새 맵을 만든다
#    서버가 꺼지면서 스스로 저장하기 때문에, 뜨기 직전인 여기서 처리해야 한다.
#
# 테스트: sh k8s/factorio/tests/seed_test.sh
set -eu

SEED_DIR="${SEED_DIR:-/seed}"
DATA_DIR="${DATA_DIR:-/factorio}"
SAVES="$DATA_DIR/saves"
MARKER="$SAVES/.restore"

mkdir -p "$DATA_DIR/config"
cp "$SEED_DIR/server-settings.json" "$DATA_DIR/config/server-settings.json"

[ -f "$MARKER" ] || exit 0

# 첫 줄만 읽고 CR·앞뒤 공백을 뗀다. 표시는 한 번만 쓰이도록 먼저 지운다.
want=$(head -n 1 "$MARKER" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
rm -f "$MARKER"

case "$want" in
  "")
    echo "restore: 표시 파일이 비어 있음 — 무시"
    ;;
  NEW)
    dest="$DATA_DIR/saves-archive/$(date -u +%Y%m%d-%H%M%S)"
    moved=0
    for f in "$SAVES"/*.zip; do
      [ -f "$f" ] || continue
      mkdir -p "$dest"
      mv "$f" "$dest/"
      moved=$((moved + 1))
    done
    echo "restore: NEW — 세이브 ${moved}개를 $dest 로 옮김"
    ;;
  *)
    # saves/ 안 파일 이름으로만 해석한다 (경로는 버림).
    name=$(basename -- "$want")
    case "$name" in
      *.zip) ;;
      *) name="$name.zip" ;;
    esac
    if [ -f "$SAVES/$name" ]; then
      touch "$SAVES/$name"
      echo "restore: $name 을 최신으로 표시"
    else
      echo "restore: $name 이 saves/ 에 없음 — 무시 (최신 세이브로 뜬다)"
    fi
    ;;
esac
