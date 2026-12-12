#!/usr/bin/env bash
set -euo pipefail

ramvex=$1
shift
assembler=("$@")
fixture=tests/fixtures/spm_vocab.asm
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

assemble() {
    local name=$1
    shift
    "${assembler[@]}" -f bin -o "$test_dir/$name" "$@" "$fixture"
}

expect_bytes() {
    local expected=$1
    shift
    printf '%b' "$expected" > "$test_dir/expected"
    "$ramvex" detokenize "$test_dir/valid.gguf" "$@" > "$test_dir/actual"
    if ! cmp -s "$test_dir/expected" "$test_dir/actual"; then
        printf 'Saída inesperada ao converter [%s].\n' "$*" >&2
        return 1
    fi
}

expect_failure() {
    local expected=$1 command=$2 status=0
    shift 2
    "$ramvex" "$command" "$@" > "$test_dir/actual" 2> "$test_dir/stderr" || status=$?
    if [[ $status != "$expected" || -s $test_dir/actual || ! -s $test_dir/stderr ]]; then
        printf 'Falha inesperada ao converter [%s]. status=%s\n' "$*" "$status" >&2
        return 1
    fi
}

assemble valid.gguf
expect_bytes 'Olá mundo' 1 3 4 2
expect_bytes 'é mundo' 5 6 4
expect_bytes 'Olá\x00 mundo' 3 7 4
expect_bytes ' mundo' 1 8 2 4
expect_bytes ' duplo' 10
expect_bytes 'x ytag<unused>' 9 11 12
expect_bytes ' ⁇ ' 0
expect_bytes '' 1 13 2
expect_bytes '\xc3' 5

expect_failure 2 detokenize
expect_failure 2 detokenize "$test_dir/valid.gguf" -1
expect_failure 2 detokenize "$test_dir/valid.gguf" 18446744073709551616
expect_failure 1 detokenize "$test_dir/valid.gguf" 3 14
expect_failure 1 detokenize "$test_dir/valid.gguf" 18446744073709551615
for variant in WRONG_MODEL WRONG_MODEL_TYPE DUPLICATE_MODEL WRONG_TOKENS_KIND WRONG_TYPES_KIND \
               WRONG_TYPES_COUNT WRONG_PIECE_TYPE MALFORMED_BYTE EMPTY_VOCAB MISSING_TYPES; do
    assemble "$variant.gguf" "-D$variant=1"
    expect_failure 1 detokenize "$test_dir/$variant.gguf" 3
done
file_bytes=$(wc -c < "$test_dir/valid.gguf")
head -c "$((file_bytes - 1))" "$test_dir/valid.gguf" > "$test_dir/truncated.gguf"
expect_failure 1 detokenize "$test_dir/truncated.gguf" 3

printf 'RAMVEX: nove sequências SentencePiece e 16 falhas controladas conferidas\n'

expect_ids() {
    local expected=$1 file=$2
    printf '%s\n' "$expected" > "$test_dir/expected"
    "$ramvex" tokenize "$test_dir/$file" "$3" > "$test_dir/actual"
    if ! cmp -s "$test_dir/expected" "$test_dir/actual"; then
        printf 'IDs BPE inesperados para [%s] em %s.\n' "$3" "$file" >&2
        return 1
    fi
}

fixture=tests/fixtures/spm_bpe.asm
assemble bpe.gguf
assemble higher.gguf -DRIGHT_SCORE=1
expect_ids '7 3' bpe.gguf 'abc'
expect_ids '4 6' higher.gguf 'abc'
expect_ids '7 3 0 6 16' bpe.gguf '  abc   bc x  '
expect_ids '0 8 9 10 11 12 13' bpe.gguf 'é😀'
expect_ids '4 14 2' bpe.gguf $'a\nb'
expect_ids '' bpe.gguf ''
expect_ids '' bpe.gguf '   '
expect_failure 2 tokenize "$test_dir/bpe.gguf"
expect_failure 2 tokenize "$test_dir/bpe.gguf" a b
expect_failure 1 tokenize "$test_dir/bpe.gguf" 'z'
for invalid in $'\xc2' $'\xed\xa0\x80' $'\xf4\x90\x80\x80' $'\xc0\xaf' $'\x80' $'\xe2A\xa1'; do
    expect_failure 1 tokenize "$test_dir/bpe.gguf" "$invalid"
done
for variant in MISSING_SCORES WRONG_SCORES_KIND WRONG_SCORES_COUNT NONFINITE_SCORE MISSING_MARKER; do
    assemble "$variant.gguf" "-D$variant=1"
    expect_failure 1 tokenize "$test_dir/$variant.gguf" abc
done
printf 'RAMVEX: sete sequências BPE e 14 erros de codificação conferidos\n'
