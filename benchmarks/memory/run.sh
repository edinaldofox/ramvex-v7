#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || $(getconf PAGESIZE) != 4096 ]]; then
    printf 'O benchmark requer um executável e páginas de 4096 bytes.\n' >&2
    exit 1
fi

bench=$1
warmup_pairs=3
measured_pairs=20
printf 'pair,strategy,reserve_ns,first_touch_ns,reuse_ns\n'

for ((pair = 1; pair <= warmup_pairs + measured_pairs; ++pair)); do
    if (( (pair - warmup_pairs) % 2 != 0 )); then
        order=(arena mmap)
    else
        order=(mmap arena)
    fi

    for strategy in "${order[@]}"; do
        sample=$("$bench" "${strategy:0:1}" | LC_ALL=C od -An -v -tu8 -w24)
        read -r reserve first_touch reuse extra <<< "$sample"
        if [[ ! $reserve =~ ^[0-9]+$ || ! $first_touch =~ ^[0-9]+$ ||
              ! $reuse =~ ^[0-9]+$ || -n $extra ]]; then
            printf 'Amostra inválida para %s.\n' "$strategy" >&2
            exit 1
        fi
        if (( pair > warmup_pairs )); then
            printf '%d,%s,%s,%s,%s\n' "$((pair - warmup_pairs))" "$strategy" \
                "$reserve" "$first_touch" "$reuse"
        fi
    done
done
