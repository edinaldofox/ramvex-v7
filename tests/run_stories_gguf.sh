#!/usr/bin/env bash
set -euo pipefail

ramvex=$1
shift
assembler=("$@")
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

assemble() {
    local filename=$1
    shift
    "${assembler[@]}" -f bin -I include/ "$@" -o "$test_dir/$filename" tests/fixtures/stories260k.asm
}

expect_failure() {
    local expected=$1 command=$2 status=0
    shift 2
    "$ramvex" "$command" "$@" > "$test_dir/actual" 2> "$test_dir/stderr" || status=$?
    if [[ $status != "$expected" || -s $test_dir/actual || ! -s $test_dir/stderr ]]; then
        printf 'Falha inesperada no perfil Stories260K para [%s]. status=%s\n' "$*" "$status" >&2
        return 1
    fi
}

assemble valid.gguf
printf '2\n' > "$test_dir/expected"
"$ramvex" stories-generate "$test_dir/valid.gguf" 1 1 > "$test_dir/actual"
cmp "$test_dir/expected" "$test_dir/actual"
for ((token = 0; token < 128; ++token)); do
    printf '2\n'
done > "$test_dir/expected"
"$ramvex" stories-generate "$test_dir/valid.gguf" 128 1 > "$test_dir/actual"
cmp "$test_dir/expected" "$test_dir/actual"

expect_failure 2 stories-generate "$test_dir/valid.gguf" 1
expect_failure 2 stories-generate "$test_dir/valid.gguf" 0 1
expect_failure 1 stories-generate "$test_dir/valid.gguf" 128 1 2
expect_failure 1 stories-generate "$test_dir/valid.gguf" 18446744073709551615 1 2 3
expect_failure 1 stories-generate "$test_dir/valid.gguf" 1 1 512
for variant in WRONG_HEADS WRONG_Q_NAME WRONG_Q_SHAPE WRONG_K_TYPE NAN_LOGIT; do
    assemble "$variant.gguf" "-D$variant=1"
    expect_failure 1 stories-generate "$test_dir/$variant.gguf" 1 1
done

printf 'RAMVEX: geração Stories260K sintética e dez falhas controladas conferidas\n'

expect_text() {
    local text=$1 file=$2 limit=$3 prompt=$4
    shift 4
    printf '%s' "$text" > "$test_dir/expected"
    "$ramvex" stories-complete "$test_dir/$file" "$limit" "$prompt" "$@" > "$test_dir/actual"
    cmp "$test_dir/expected" "$test_dir/actual"
}

assemble text.gguf -DWITH_TOKENIZER=1
expect_text 'b' text.gguf 5 ''
expect_text 'b' text.gguf 5 '   '
expect_text ' b' text.gguf 5 'a'
expect_text ' b' text.gguf 1 'a'
expect_text '' text.gguf 5 'b'

assemble bytes.gguf -DWITH_TOKENIZER=1 -DBYTE_OUTPUT=1
expect_text 'é' bytes.gguf 5 ''
expect_text '�' bytes.gguf 1 ''
expect_text '' bytes.gguf 5 'é'

assemble loop.gguf -DWITH_TOKENIZER=1 -DLOOP_OUTPUT=1
printf -v limit_prompt '%127s' ''
limit_prompt=${limit_prompt// /a}
expect_text ' b' loop.gguf 18446744073709551615 "$limit_prompt"
printf -v all_tokens '%s b' b
for ((token = 2; token < 128; ++token)); do
    all_tokens+=' b'
done
expect_text "$all_tokens" loop.gguf 18446744073709551615 ''
expect_failure 1 stories-complete "$test_dir/loop.gguf" 1 "${limit_prompt}a"

expect_failure 2 stories-complete "$test_dir/text.gguf" 1
expect_failure 2 stories-complete "$test_dir/text.gguf" 0 a
expect_failure 2 stories-complete "$test_dir/text.gguf" 18446744073709551616 a
expect_failure 1 stories-complete "$test_dir/text.gguf" 1 $'\xc3'
expect_failure 1 stories-complete "$test_dir/valid.gguf" 1 a
for variant in MISSING_EOS SAME_EOS NONCONTROL_EOS OUTSIDE_EOS WRONG_EOS_TYPE DUPLICATE_BOS SHORT_VOCAB LATE_FAILURE; do
    assemble "$variant.gguf" -DWITH_TOKENIZER=1 "-D$variant=1"
    expect_failure 1 stories-complete "$test_dir/$variant.gguf" 5 a
done

printf 'RAMVEX: dez continuações e 14 falhas de texto conferidas\n'

expect_verified() {
    local expected=$1 model=$2
    shift 2
    printf '%s\n' "$expected" > "$test_dir/expected"
    "$ramvex" stories-verify "$test_dir/$model" "$@" > "$test_dir/actual"
    cmp "$test_dir/expected" "$test_dir/actual"
}

expect_verified $'5\n5\n5' loop.gguf 17 -- 5 5
expect_verified $'5\n5' loop.gguf 17 -- 5 6 7
expect_verified '5' loop.gguf 17 -- 6 5
expect_verified '5' loop.gguf 17 --
expect_verified $'5\n29' text.gguf 17 -- 5 29 7
expect_verified $'5\n29' text.gguf 17 -- 5 6 7
expect_verified '29' text.gguf 17 5 -- 6
full_prefix=(17)
for ((token = 1; token < 128; ++token)); do
    full_prefix+=(5)
done
expect_verified '5' loop.gguf "${full_prefix[@]}" -- 29
expect_failure 1 stories-verify "$test_dir/loop.gguf" "${full_prefix[@]}" -- 5
expect_failure 2 stories-verify "$test_dir/text.gguf" 17 5
expect_failure 2 stories-verify "$test_dir/text.gguf" 17 -- --
expect_failure 2 stories-verify "$test_dir/text.gguf" -- 5
expect_failure 1 stories-verify "$test_dir/text.gguf" 17 -- 29 512
expect_failure 1 stories-verify "$test_dir/MISSING_EOS.gguf" 17 -- 5
expect_failure 1 stories-verify "$test_dir/LATE_FAILURE.gguf" 17 -- 5 6
printf 'RAMVEX: oito rodadas greedy e sete falhas de verificação conferidas\n'

expect_automatic() {
    local file=$1 limit=$2 prompt=$3 window=$4
    "$ramvex" stories-complete "$test_dir/$file" "$limit" "$prompt" > "$test_dir/expected"
    "$ramvex" stories-complete "$test_dir/$file" "$limit" "$prompt" --draft-window "$window" > "$test_dir/actual"
    cmp "$test_dir/expected" "$test_dir/actual"
}

expect_automatic loop.gguf 24 'b b b b b b' 8
expect_automatic loop.gguf 18446744073709551615 '' 8
expect_automatic loop.gguf 18446744073709551615 "$limit_prompt" 8
expect_automatic text.gguf 7 'a a a' 1
expect_automatic text.gguf 7 'a a a' 0
expect_automatic text.gguf 7 'b' 8
expect_automatic bytes.gguf 1 '' 8
assemble fallback.gguf -DWITH_TOKENIZER=1 -DPROPOSAL_FAILURE=1
# O rascunho copiado após o primeiro "a" contém o ID 8 e falha nos logits.
expect_failure 1 stories-verify "$test_dir/fallback.gguf" 17 3 7 8 3 -- 7 8 3
expect_automatic fallback.gguf 5 'aé a' 8
expect_failure 1 stories-complete "$test_dir/loop.gguf" 2 "${limit_prompt}a" --draft-window 8
expect_failure 2 stories-complete "$test_dir/loop.gguf" 2 'b b' --draft-window 9
expect_failure 2 stories-complete "$test_dir/loop.gguf" 2 'b b' --draft-window -1
expect_failure 2 stories-complete "$test_dir/loop.gguf" 2 'b b' --draft-window
expect_failure 2 stories-complete "$test_dir/loop.gguf" 2 'b b' --window 8
printf 'RAMVEX: oito gerações automáticas e seis falhas de janela conferidas\n'

assemble sample.gguf -DWITH_TOKENIZER=1 -DSHARP_OUTPUT=1
assemble sample-loop.gguf -DWITH_TOKENIZER=1 -DSHARP_OUTPUT=1 -DLOOP_OUTPUT=1
assemble sample-fallback.gguf -DWITH_TOKENIZER=1 -DSHARP_OUTPUT=1 -DPROPOSAL_FAILURE=1
expect_text ' b' sample.gguf 5 a --sample-seed 0
expect_text '' sample.gguf 5 b --draft-window 8 --sample-seed 18446744073709551615
printf -v eleven ' b%.0s' {1..11}
expect_text "$eleven" sample-loop.gguf 11 'b b b b b b' --sample-seed 17 --draft-window 8
expect_text "$eleven" sample-loop.gguf 11 'b b b b b b' --draft-window 8 --sample-seed 17
expect_text ' b' sample-loop.gguf 11 "$limit_prompt" --draft-window 8 --sample-seed 17
expect_text ' b' sample-fallback.gguf 5 'aé a' --draft-window 8 --sample-seed 17
for seed in -1 18446744073709551616 ''; do
    expect_failure 2 stories-complete "$test_dir/sample.gguf" 5 a --sample-seed "$seed"
done
expect_failure 2 stories-complete "$test_dir/sample.gguf" 5 a --sample-seed
expect_failure 2 stories-complete "$test_dir/sample.gguf" 5 a --sample-seed 17 --sample-seed 0
expect_failure 2 stories-complete "$test_dir/sample.gguf" 5 a --draft-window 0 --draft-window 8
expect_failure 2 stories-complete "$test_dir/sample.gguf" 5 a --sample-seed 17 --draft-window 9
printf 'RAMVEX: seis continuações com semente e sete erros de opções conferidos\n'

expect_automatic loop.gguf 24 'b b b b b b' auto
expect_automatic text.gguf 7 'a a a' auto
expect_automatic fallback.gguf 5 'aé a' auto
expect_text "$eleven" sample-loop.gguf 11 'b b b b b b' --sample-seed 17 --draft-window auto
expect_text "$eleven" sample-loop.gguf 11 'b b b b b b' --draft-window auto --sample-seed 17
expect_text ' b' sample-loop.gguf 11 "$limit_prompt" --draft-window auto --sample-seed 17
expect_text '' sample.gguf 5 b --draft-window auto --sample-seed 17
expect_failure 2 stories-complete "$test_dir/loop.gguf" 2 a --draft-window automatic
printf 'RAMVEX: sete gerações adaptativas e um valor de janela inválido conferidos\n'

avx2_notice='Stories260K: CPU escalar após indisponibilidade de AVX2/FMA.'
if "$ramvex" cpu-info | grep -qx 'avx2=1' && "$ramvex" cpu-info | grep -qx 'fma=1'; then
    avx2_notice='Stories260K: AVX2/FMA habilitado para as projeções.'
fi
expect_avx2() {
    local file=$1
    shift
    "$ramvex" stories-complete "$test_dir/$file" "$@" > "$test_dir/expected"
    "$ramvex" stories-complete "$test_dir/$file" "$@" --backend avx2 > "$test_dir/actual" 2> "$test_dir/stderr"
    cmp "$test_dir/expected" "$test_dir/actual"
    printf '%s\n' "$avx2_notice" | cmp - "$test_dir/stderr"
}
expect_avx2 loop.gguf 20 'b b b b b' --draft-window auto
expect_avx2 sample-loop.gguf 11 'b b b b b b' --draft-window 8 --sample-seed 17
expect_avx2 text.gguf 5 b
expect_avx2 loop.gguf 11 "$limit_prompt"
expect_failure 1 stories-complete "$test_dir/LATE_FAILURE.gguf" 5 a --backend avx2
printf 'RAMVEX: quatro continuações e um erro de cálculo conferidos com --backend avx2\n'

assemble q8.gguf -DWITH_TOKENIZER=1 -DQ8_OUTPUT=1
expect_text "$eleven" q8.gguf 11 'b b b b b b' --sample-seed 17 --draft-window 8
expect_text "$eleven" q8.gguf 11 'b b b b b b' --sample-seed 17 --draft-window auto
expect_text ' b' q8.gguf 11 "$limit_prompt"
expect_verified $'5\n5\n5' q8.gguf 17 -- 5 5
expect_avx2 q8.gguf 11 'b b b b b b' --sample-seed 17 --draft-window 8
assemble q8-bad-scale.gguf -DWITH_TOKENIZER=1 -DQ8_OUTPUT=1 -DQ8_BAD_SCALE=1
expect_failure 1 stories-complete "$test_dir/q8-bad-scale.gguf" 5 a
expect_failure 1 stories-complete "$test_dir/q8-bad-scale.gguf" 5 a --backend avx2
printf 'RAMVEX: cinco caminhos com a projeção Q8_0 e rejeição de escala NaN conferidos\n'
