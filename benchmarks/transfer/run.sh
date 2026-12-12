#!/usr/bin/env bash
set -euo pipefail

options=()
columns=5
if [[ ${1:-} == --fence ]]; then
    options+=(--fence)
    columns=6
    shift
fi

if [[ $# -lt 2 || $# -gt 3 || ! $2 =~ ^[0-9]+$ || ( $# -eq 3 && ! $3 =~ ^[0-9]+$ ) ]]; then
    printf 'Uso: bash benchmarks/transfer/run.sh [--fence] <executável> <índice GPU> [segundo índice]\n' >&2
    exit 2
fi

bench=$1
shift
"$bench" "${options[@]}" "$@" | LC_ALL=C od -An -v -tu8 -w"$((columns * 8))" |
    awk -v gpu0="$1" -v gpu1="${2:-}" -v columns="$columns" '
    NF != columns || (columns == 6 && ($6 <= 0 || $6 > $5)) { exit 1 }
    NR == 1 {
        header = "repetition,bytes,devices,gpu0,gpu1,submit_ns,collect_ns"
        print header (columns == 6 ? ",fence_ns" : "")
    }
    {
        printf "%s,%s,%s,%s,%s,%s,%s", $1, $2, $3, gpu0, gpu1, $4, $5
        print (columns == 6 ? "," $6 : "")
    }
    END { if (NR != 160) exit 1 }
'
