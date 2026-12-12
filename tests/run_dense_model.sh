#!/usr/bin/env bash
set -euo pipefail

ramvex=$1
session_test=$2
shift 2
assembler=("$@")
fixture=tests/fixtures/dense_demo.asm
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

assemble() {
    local file=$1
    shift
    "${assembler[@]}" -f bin -o "$test_dir/$file" "$@" "$fixture"
}

expect_token() {
    local expected=$1 model=$2 actual
    shift 2
    actual=$("$ramvex" next-token "$test_dir/$model" "$@")
    if [[ $actual != "$expected" ]]; then
        printf 'Token incorreto em %s para [%s]. esperado=%s, obtido=%s\n' \
            "$model" "$*" "$expected" "$actual" >&2
        return 1
    fi
}

expect_failure() {
    local expected=$1 command=$2 status=0
    shift 2
    "$ramvex" "$command" "$@" > "$test_dir/stdout" 2> "$test_dir/stderr" || status=$?
    if [[ $status != "$expected" || -s $test_dir/stdout || ! -s $test_dir/stderr ]]; then
        printf 'Falha inesperada para [%s]. status=%s\n' "$*" "$status" >&2
        cat "$test_dir/stdout" "$test_dir/stderr" >&2
        return 1
    fi
}

assemble valid.gguf
# IDs esperados calculados por uma referência escalar independente.
expect_token 2 valid.gguf 1 3 0
expect_token 2 valid.gguf 0
expect_token 3 valid.gguf 0 1
expect_token 2 valid.gguf 3 1
expect_token 3 valid.gguf 0 1 2 3 4 0 1 2 3 4 0 1 2 3 4 0 1
expect_token 2 valid.gguf 0 1 2 3 4 0 1 2 3 4 0 1 2 3 4 0 1 2 3 4
assemble tied.gguf -DTIE_HEAD=1
expect_token 0 tied.gguf 1 3 0

expect_failure 2 next-token
expect_failure 2 next-token "$test_dir/valid.gguf"
expect_failure 2 next-token "$test_dir/valid.gguf" -1
expect_failure 2 next-token "$test_dir/valid.gguf" 1z
expect_failure 2 next-token "$test_dir/valid.gguf" ''
expect_failure 2 next-token "$test_dir/valid.gguf" 18446744073709551616
expect_failure 1 next-token "$test_dir/valid.gguf" 18446744073709551615
expect_failure 1 next-token "$test_dir/valid.gguf" 5
expect_failure 1 next-token "$test_dir/missing.gguf" 0
expect_failure 1 next-token "$test_dir/valid.gguf" 0 1 2 3 4 0 1 2 3 4 0 1 2 3 4 0 1 2 3 4 0
for variant in WRONG_ARCH MISSING_ARCH DUPLICATE_ARCH WRONG_DTYPE WRONG_SHAPE DUPLICATE_NAME NONFINITE_WEIGHT; do
    assemble "$variant.gguf" "-D$variant=1"
    expect_failure 1 next-token "$test_dir/$variant.gguf" 0
done
size=$(wc -c < "$test_dir/valid.gguf")
head -c "$((size - 1))" "$test_dir/valid.gguf" > "$test_dir/truncated.gguf"
expect_failure 1 next-token "$test_dir/truncated.gguf" 0

printf 'RAMVEX: sete previsões GGUF e falhas controladas conferidas pela CLI\n'

expect_generation() {
    local model=$1 count=$2 actual expected= token step
    shift 2
    local prefix=("$@")
    actual=$("$ramvex" generate "$test_dir/$model" "$count" "${prefix[@]}")
    for ((step=0; step<count; step++)); do
        token=$("$ramvex" next-token "$test_dir/$model" "${prefix[@]}")
        expected+=${expected:+$'\n'}$token
        prefix+=("$token")
    done
    if [[ $actual != "$expected" ]]; then
        printf 'Decode incremental divergiu para %s com %s passos\n' "$model" "$count" >&2
        return 1
    fi
}

expect_generation valid.gguf 18 1 3 0
expect_generation valid.gguf 20 4
expect_generation valid.gguf 1 3 1
expect_generation tied.gguf 5 1 3 0

expect_failure 2 generate "$test_dir/valid.gguf" 2
expect_failure 2 generate "$test_dir/valid.gguf" 0 1
expect_failure 2 generate "$test_dir/valid.gguf" -1 1
expect_failure 2 generate "$test_dir/valid.gguf" 18446744073709551616 1
expect_failure 1 generate "$test_dir/valid.gguf" 18446744073709551615 1 3 0
expect_failure 1 generate "$test_dir/valid.gguf" 19 1 3 0
expect_failure 1 generate "$test_dir/valid.gguf" 2 1 5
expect_failure 1 generate "$test_dir/missing.gguf" 2 1
assemble nonfinite_head.gguf -DNONFINITE_HEAD=1
expect_failure 1 generate "$test_dir/nonfinite_head.gguf" 2 1 3 0
printf 'RAMVEX: 44 previsões incrementais conferidas com o prefixo completo\n'

"$session_test" "$test_dir/nonfinite_head.gguf"
