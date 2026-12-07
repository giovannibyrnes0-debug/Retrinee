#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources/Shared/AutoMix" && pwd)
OUT=$(mktemp -d "${TMPDIR:-/tmp}/automix-core-check.XXXXXX")
trap 'rm -rf "$OUT"' EXIT
${CC:-cc} -std=c11 -O2 -Wall -Wextra -Werror -I"$SRC" \
    "$HERE/core-check.c" "$SRC/RTTrackAnalyzer.c" "$SRC/RTMixPlanner.c" -lm \
    -o "$OUT/automix-core-check"
"$OUT/automix-core-check"
${CC:-cc} -std=c11 -O2 -Wall -Wextra -Werror -I"$SRC" \
    "$HERE/adaptive-check.c" -lm -o "$OUT/automix-adaptive-check"
"$OUT/automix-adaptive-check"
