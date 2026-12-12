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
assemble q8.gguf -DQ8_0=1
check q8.gguf q
head -c $((336 + 34 - 1)) "$test_dir/q8.gguf" > "$test_dir/q8-truncated.gguf"
check q8-truncated.gguf i

size=$(wc -c < "$test_dir/valid.gguf")
for ((length = 0; length < size; ++length)); do
    head -c "$length" "$test_dir/valid.gguf" > "$test_dir/truncated.gguf"
    if ! check truncated.gguf i; then
        printf 'Comprimento truncado de %d bytes.\n' "$length" >&2
        exit 1
    fi
done

for variant in BAD_MAGIC BAD_COUNT BAD_METADATA_TYPE BAD_ALIGNMENT DUPLICATE_ALIGNMENT BAD_RANK \
               OUTSIDE_OFFSET OVERLAP UNALIGNED_OFFSET Q8_BAD_ROW Q8_OVERLAP; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" i
done
for variant in OLD_VERSION BAD_DTYPE DEEP_ARRAY; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" u
done
check BAD_DTYPE.gguf p
for variant in ARRAY_OVERFLOW DIM_OVERFLOW BYTE_COUNT_OVERFLOW OFFSET_OVERFLOW Q8_SIZE_OVERFLOW; do
    assemble "$variant.gguf" "-D$variant=1"
    check "$variant.gguf" o
done

mkdir "$test_dir/directory"
check directory i
mkfifo "$test_dir/pipe"
check pipe i
printf 'RAMVEX: testes GGUF passaram (%d truncamentos verificados)\n' "$size"
printf 'RAMVEX: tamanho, consulta e quatro rejeições de GGUF Q8_0 conferidos\n'
printf 'RAMVEX: inspeção de metadados confere arquitetura e bloqueia a vista dos pesos\n'
