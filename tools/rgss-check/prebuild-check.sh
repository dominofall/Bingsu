#!/bin/sh
# 빌드·업로드 전 RGSS 회귀 점검 (Ruby 훅 단위 테스트 + 울타리 fence.c 유니코드 검증 + 선택적 시뮬레이터 실행)
#
# 사용:
#   tools/rgss-check/prebuild-check.sh                       # 빠른 점검만 (Ruby 훅 + fence.c, ~2초)
#   tools/rgss-check/prebuild-check.sh --sim <UDID>          # + 시뮬레이터 게임 회귀 점검
#   tools/rgss-check/prebuild-check.sh --sim <UDID> -a <app> # + 앱 설치 후 시뮬레이터 점검
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"

SIM_UDID=""
APP_PATH=""
EXTRA_GAMES=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --sim) SIM_UDID="$2"; shift 2 ;;
        -a) APP_PATH="$2"; shift 2 ;;
        *) EXTRA_GAMES="$EXTRA_GAMES \"$1\""; shift ;;
    esac
done

echo "=== 1/2 Ruby 훅 무한 재귀 방지 점검 (hook-test.rb) ==="
ruby "$HERE/hook-test.rb"

echo ""
echo "=== 2/2 울타리(fence.c) 유니코드·보호 구역 점검 ==="
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bingsu-fence-test.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

cat >"$TMP_DIR/fence_driver.c" <<'EOF'
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

void mkxp_fenceReset(void);
void mkxp_fenceAdd(const char *path, int kind);
void mkxp_fenceEnable(int on);
int mkxp_fenceAllows(const char *path, int write);
int mkxp_fenceDenials(void);

int main(int argc, char **argv) {
    if (argc < 6) return 2;
    const char *protect = argv[1];
    const char *game_nfd = argv[2];
    const char *game_nfc = argv[3];
    const char *kor_nfd = argv[4];
    const char *kor_nfc = argv[5];

    mkxp_fenceReset();
    mkxp_fenceAdd(protect, 3);
    mkxp_fenceAdd(game_nfd, 1);
    mkxp_fenceAdd(kor_nfd, 1);
    mkxp_fenceEnable(1);

    // 악센트(é) NFC/NFD 읽기·쓰기 통과 (소원의 별)
    assert(mkxp_fenceAllows(game_nfd, 0) == 1);
    assert(mkxp_fenceAllows(game_nfc, 0) == 1);
    assert(mkxp_fenceAllows(game_nfc, 1) == 1);
    // 한글 NFC/NFD 읽기·쓰기 통과 (포켓몬 Z 한글패치 등)
    assert(mkxp_fenceAllows(kor_nfd, 0) == 1);
    assert(mkxp_fenceAllows(kor_nfc, 0) == 1);
    assert(mkxp_fenceAllows(kor_nfc, 1) == 1);
    // 보호 구역 안 다른 폴더는 읽기·쓰기 모두 거부
    char other[1024];
    snprintf(other, sizeof other, "%s/other-game", protect);
    assert(mkxp_fenceAllows(other, 0) == 0);
    assert(mkxp_fenceAllows(other, 1) == 0);
    // 상위 탈출(..) 거부
    char escape[1024];
    snprintf(escape, sizeof escape, "%s/../other-game", game_nfc);
    assert(mkxp_fenceAllows(escape, 0) == 0);
    assert(mkxp_fenceAllows(escape, 1) == 0);

    printf("[fence-test] 완료: 악센트(é)·한글 NFC/NFD 통과, 보호 구역·탈출 차단 확인\n");
    return 0;
}
EOF

# macOS 호스트에서 fence.c 의 check/canonical 로직만 단독 검증 (심볼 가로채기 없이)
# fence.c 의 __asm__("_open") 등은 호스트 실행 파일에서 libc 와 충돌하므로 전처리 매크로로 이름만 분리
python3 - "$ROOT/BingsuApp/BrassBowl/fence.c" "$TMP_DIR/fence_host.c" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
src = re.sub(r'\s*__asm__\("[^"]+"\)', '', src)
open(sys.argv[2], "w", encoding="utf-8").write(src)
PY

clang -O2 -Wall -Wno-unused-function -o "$TMP_DIR/fence_test" "$TMP_DIR/fence_host.c" "$TMP_DIR/fence_driver.c"

python3 - "$TMP_DIR" <<'PY'
import os, subprocess, sys, unicodedata
tmp = sys.argv[1]
prot = os.path.join(tmp, "container")
os.makedirs(prot, exist_ok=True)
g_nfd = os.path.join(prot, unicodedata.normalize("NFD", "pokémon-wishing-star"))
g_nfc = os.path.join(prot, unicodedata.normalize("NFC", "pokémon-wishing-star"))
k_nfd = os.path.join(prot, unicodedata.normalize("NFD", "포켓몬-z-한글"))
k_nfc = os.path.join(prot, unicodedata.normalize("NFC", "포켓몬-z-한글"))
os.makedirs(g_nfd, exist_ok=True)
os.makedirs(k_nfd, exist_ok=True)
os.makedirs(os.path.join(prot, "other-game"), exist_ok=True)
r = subprocess.run([os.path.join(tmp, "fence_test"), prot, g_nfd, g_nfc, k_nfd, k_nfc])
sys.exit(r.returncode)
PY

if [ -n "$SIM_UDID" ]; then
    echo ""
    echo "=== 시뮬레이터 회귀 점검 (rgss-check.sh) ==="
    if [ -n "$APP_PATH" ]; then
        "$HERE/rgss-check.sh" -d "$SIM_UDID" -a "$APP_PATH" -l prebuild -p "auto" --keys "18:KeyC,22:KeyC,26:KeyC"
    else
        "$HERE/rgss-check.sh" -d "$SIM_UDID" -l prebuild -p "auto" --keys "18:KeyC,22:KeyC,26:KeyC"
    fi
fi

echo ""
echo "[prebuild-check] 모든 점검 통과"
