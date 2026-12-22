#!/bin/sh
# Values held across a collection, checked over C syntax (tools/check-roots.shen).
#   sh tools/check-roots.sh SHEN sources [ADAPTER GRAMMAR]   include/shen.h and the C over it
#       (each file that names shen_vm) against tools/check-roots-known.txt (make check-roots, test-tree-sitter)
#   sh tools/check-roots.sh SHEN fixture [ADAPTER GRAMMAR]   tests/check_roots_fixture.c (test-tree-sitter)
# It takes the Tree-sitter adapter and C grammar from tools/tree-sitter-c.sh, built once into
# build/tree-sitter-c from make deps-tree-sitter's sources, unless given them.
set -eu
status=0
SHEN=$1
mode=$2
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
if command -v cygpath > /dev/null; then dir=$(cygpath -m "$dir"); fi
if [ $# -ge 4 ]; then
    adapter=$3
    grammar=$4
else
    built=$(sh tools/tree-sitter-c.sh build/tree-sitter-c)
    adapter=$(echo "$built" | sed -n 1p)
    grammar=$(echo "$built" | sed -n 2p)
fi
known=tools/check-roots-known.txt
case $mode in
    sources|legacy) files="$(find include lib tests -name '*.[ch]' \
        ! -name check_roots_fixture.c | xargs grep -l shen_vm | sort)"
        if [ "$mode" = legacy ]; then
            files="$(ls legacy/runtime/*.c legacy/runtime/*.h) $files"
            known=legacy/tools/check-roots-known.txt
        fi ;;
    fixture) files=tests/check_roots_fixture.c ;;
    *) echo "usage: sh tools/check-roots.sh SHEN sources|legacy|fixture [ADAPTER GRAMMAR]" >&2; exit 2 ;;
esac
list=$(for f in $files; do printf ' "%s"' "$f"; done)
"$SHEN" eval -e "(set treesitter.*adapter-files* [\"$adapter\"])" -m tools/check-roots.shenmod \
    -e "(check-roots.main \"$grammar\" \"$mode\" [$list] \"$known\")" > "$dir/out" 2>&1 ||
    status=$?
if [ "$mode" = fixture ]; then
    grep -a '^FAIL\|^[0-9]* passed' "$dir/out" | awk '{ print } END { exit !/ 0 failed/ }'
else
    cat "$dir/out"
    exit ${status:-0}
fi
