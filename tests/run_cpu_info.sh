#!/usr/bin/env bash
set -euo pipefail

ramvex=$1
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

"$ramvex" cpu-info > "$test_dir/stdout" 2> "$test_dir/stderr"
test ! -s "$test_dir/stderr"
mapfile -t lines < "$test_dir/stdout"
[[ ${#lines[@]} -eq 3 ]]
[[ ${lines[0]} =~ ^avx=[01]$ ]]
[[ ${lines[1]} =~ ^avx2=[01]$ ]]
[[ ${lines[2]} =~ ^fma=[01]$ ]]
if [[ ${lines[0]} == avx=0 ]]; then
    [[ ${lines[1]} == avx2=0 && ${lines[2]} == fma=0 ]]
fi

status=0
"$ramvex" cpu-info extra > "$test_dir/stdout" 2> "$test_dir/stderr" || status=$?
test "$status" -eq 2
test ! -s "$test_dir/stdout"
test -s "$test_dir/stderr"
printf 'RAMVEX: formato e falha de argumentos da CLI cpu-info conferidos\n'
