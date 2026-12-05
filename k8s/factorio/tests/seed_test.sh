#!/bin/sh
# seed.sh (initContainer 스크립트) 테스트. 실행: sh k8s/factorio/tests/seed_test.sh
# 실제 컨테이너와 같은 셸로: SEED_SHELL="busybox sh" sh k8s/factorio/tests/seed_test.sh
set -u

SEED_SH="$(cd "$(dirname "$0")/../manifests" && pwd)/seed.sh"
fails=0
rc=0

setup() {
  T=$(mktemp -d)
  export SEED_DIR="$T/seed" DATA_DIR="$T/data"
  mkdir -p "$SEED_DIR" "$DATA_DIR/saves" "$DATA_DIR/config"
  echo '{"name":"t"}' > "$SEED_DIR/server-settings.json"
}

run() {
  # shellcheck disable=SC2086 — "busybox sh" 처럼 두 단어일 수 있다
  ${SEED_SHELL:-sh} "$SEED_SH" > "$T/out" 2>&1
  rc=$?
}

# 조건이 거짓이면 실패로 센다. 사용: check <케이스> <설명> <test 인자...>
check() {
  case_name=$1; what=$2; shift 2
  if ! "$@"; then
    echo "FAIL $case_name: $what"
    [ -f "$T/out" ] && sed 's/^/    /' "$T/out"
    fails=$((fails + 1))
  fi
}

newest() { ls -t "$DATA_DIR"/saves/*.zip 2>/dev/null | head -1 | xargs -r basename; }
zip_count() { find "$DATA_DIR/saves" -maxdepth 1 -name '*.zip' | wc -l | tr -d ' '; }
old_new() { # a.zip 이 최신, b.zip 이 옛것
  echo b > "$DATA_DIR/saves/b.zip"; touch -d '2020-01-01' "$DATA_DIR/saves/b.zip"
  echo a > "$DATA_DIR/saves/a.zip"
}

# --- settings_copied
setup; run
check settings_copied "exit 0" [ "$rc" -eq 0 ]
check settings_copied "설정 파일 복사" cmp -s "$SEED_DIR/server-settings.json" "$DATA_DIR/config/server-settings.json"

# --- no_marker
setup; old_new; run
check no_marker "exit 0" [ "$rc" -eq 0 ]
check no_marker "a.zip 이 그대로 최신" [ "$(newest)" = a.zip ]
check no_marker "보관 폴더 안 생김" [ ! -e "$DATA_DIR/saves-archive" ]

# --- restore_named
setup; old_new; echo 'b.zip' > "$DATA_DIR/saves/.restore"; run
check restore_named "exit 0" [ "$rc" -eq 0 ]
check restore_named "b.zip 이 최신" [ "$(newest)" = b.zip ]
check restore_named "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- restore_no_ext_crlf (.zip 없음 + CRLF)
setup; old_new; printf 'b\r\n' > "$DATA_DIR/saves/.restore"; run
check restore_no_ext_crlf "b.zip 이 최신" [ "$(newest)" = b.zip ]
check restore_no_ext_crlf "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- restore_spaces (앞뒤 공백)
setup; old_new; printf ' b \n' > "$DATA_DIR/saves/.restore"; run
check restore_spaces "b.zip 이 최신" [ "$(newest)" = b.zip ]

# --- restore_missing (없는 세이브)
setup; old_new; echo 'nope.zip' > "$DATA_DIR/saves/.restore"; run
check restore_missing "exit 0" [ "$rc" -eq 0 ]
check restore_missing "a.zip 이 그대로 최신" [ "$(newest)" = a.zip ]
check restore_missing "없는 파일을 만들지 않음" [ ! -e "$DATA_DIR/saves/nope.zip" ]
check restore_missing "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- restore_traversal (saves 밖 경로)
setup; old_new
echo pw > "$DATA_DIR/config/rconpw"; touch -d '2020-01-01' "$DATA_DIR/config/rconpw"
before=$(stat -c %Y "$DATA_DIR/config/rconpw")
echo '../config/rconpw' > "$DATA_DIR/saves/.restore"; run
check restore_traversal "exit 0" [ "$rc" -eq 0 ]
check restore_traversal "saves 밖 파일 안 건드림" [ "$(stat -c %Y "$DATA_DIR/config/rconpw")" = "$before" ]
check restore_traversal "saves 안에 새 파일 안 생김" [ "$(zip_count)" = 2 ]
check restore_traversal "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- new_map
setup; old_new; echo 'NEW' > "$DATA_DIR/saves/.restore"; run
check new_map "exit 0" [ "$rc" -eq 0 ]
check new_map "saves 에 zip 없음" [ "$(zip_count)" = 0 ]
check new_map "a.zip 보관됨" [ "$(find "$DATA_DIR/saves-archive" -name a.zip 2>/dev/null | wc -l | tr -d ' ')" = 1 ]
check new_map "b.zip 보관됨" [ "$(find "$DATA_DIR/saves-archive" -name b.zip 2>/dev/null | wc -l | tr -d ' ')" = 1 ]
check new_map "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- new_map_empty (세이브 없음)
setup; echo 'NEW' > "$DATA_DIR/saves/.restore"; run
check new_map_empty "exit 0" [ "$rc" -eq 0 ]
check new_map_empty "빈 보관 폴더 안 만듦" [ ! -e "$DATA_DIR/saves-archive" ]
check new_map_empty "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- empty_marker
setup; old_new; : > "$DATA_DIR/saves/.restore"; run
check empty_marker "exit 0" [ "$rc" -eq 0 ]
check empty_marker "a.zip 이 그대로 최신" [ "$(newest)" = a.zip ]
check empty_marker "표시 파일 삭제" [ ! -e "$DATA_DIR/saves/.restore" ]

# --- no_saves_dir (첫 기동: saves 폴더 자체가 없음)
setup; rmdir "$DATA_DIR/saves" "$DATA_DIR/config"; run
check no_saves_dir "exit 0" [ "$rc" -eq 0 ]
check no_saves_dir "설정 파일 복사" [ -f "$DATA_DIR/config/server-settings.json" ]

if [ "$fails" -gt 0 ]; then
  echo "$fails 개 실패"
  exit 1
fi
echo "PASS"
