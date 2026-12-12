#!/usr/bin/env bash
set -euo pipefail

test_binary=$1
shift
assembler=("$@")
fixture=tests/fixtures/gguf.asm
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

assemble() {
    local destination=$1
    shift
    "${assembler[@]}" -f bin -o "$test_dir/$destination" "$@" "$fixture"
}

check() {
    local name=$1 expected=$2
    if ! "$test_binary" "$test_dir/$name" "$expected"; then
        printf 'Caso GGUF %s falhou.\n' "$name" >&2
        return 1
    fi
}

assemble valid.gguf
check valid.gguf a
assemble default.gguf -DDEFAULT_ALIGNMENT=1
check default.gguf d
assemble empty.gguf -DEMPTY=1
check empty.gguf e

size=$(wc -c < "$test_dir/valid.gguf")
for ((length = 0; length < size; ++length)); do
    head -c "$length" "$test_dir/valid.gguf" > "$test_dir/truncated.gguf"
    if ! check truncated.gguf i; then
        printf 'Comprimento truncado de %d bytes.\n' "$length" >&2
        exit 1
    fi
done

for variant in BAD_MAGIC BAD_COUNT BAD_METADATA_TYPE BAD_ALIGNMENT DUPLICATE_ALIGNMENT BAD_RANK \
               OUTSIDE_OFFSET OVERLAP UNALIGNED_OFFSET; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" i
done
for variant in OLD_VERSION BAD_DTYPE DEEP_ARRAY; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" u
done
for variant in ARRAY_OVERFLOW DIM_OVERFLOW BYTE_COUNT_OVERFLOW OFFSET_OVERFLOW; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" o
done

mkdir "$test_dir/directory"
check directory i
mkfifo "$test_dir/pipe"
check pipe i
printf 'RAMVEX: testes GGUF passaram (%d truncamentos verificados)\n' "$size"
