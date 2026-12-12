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
    "${assembler[@]}" -f bin -I include/ "$@" -o "$test_dir/$filename" tests/fixtures/gguf_info.asm
}

expect_error() {
    local expected=$1 diagnostic=$2 result=0
    shift 2
    "$ramvex" "$@" > "$test_dir/actual" 2> "$test_dir/diagnostic" || result=$?
    test "$result" -eq "$expected"
    test ! -s "$test_dir/actual"
    grep -Fq "$diagnostic" "$test_dir/diagnostic"
}

assemble qwen.gguf
assemble qwen-f32.gguf -DF32_TENSOR=1
cat > "$test_dir/expected" <<'TEXT'
tensor_count=1
general.architecture=qwen3
general.name=Qwen3?teste
general.size_label=0.6B
general.file_type=15
tokenizer.ggml.model=gpt2
tokenizer.ggml.pre=qwen2
TEXT
sed 's/general.file_type=15/general.file_type=0/' "$test_dir/expected" > "$test_dir/expected-f32"
for file in qwen.gguf qwen-f32.gguf; do
    model="$test_dir/$file"
    expected="$test_dir/expected"
    if [[ $file == qwen-f32.gguf ]]; then
        expected="$test_dir/expected-f32"
    fi
    "$ramvex" gguf-info "$model" > "$test_dir/actual"
    cmp "$expected" "$test_dir/actual"
    expect_error 1 'GGUF incompatível' stories-complete "$model" 4 'Teste'
    expect_error 1 'GGUF incompatível' stories-generate "$model" 1 1
    expect_error 1 'GGUF incompatível' stories-verify "$model" 1 --
    expect_error 1 'GGUF incompatível' generate "$model" 1 1
    expect_error 1 'GGUF incompatível' next-token "$model" 1
done

expect_error 2 'Comando desconhecido' "$test_dir/qwen.gguf"
expect_error 2 'gguf-info <modelo.gguf>' gguf-info
expect_error 2 'gguf-info <modelo.gguf>' gguf-info "$test_dir/qwen.gguf" extra
expect_error 1 'Falha ao ler' gguf-info "$test_dir/ausente.gguf"
mkdir "$test_dir/diretorio"
mkfifo "$test_dir/pipe"
expect_error 1 'Falha ao ler' gguf-info "$test_dir/diretorio"
expect_error 1 'Falha ao ler' gguf-info "$test_dir/pipe"
head -c 70 "$test_dir/qwen.gguf" > "$test_dir/truncated.gguf"
expect_error 1 'Falha ao ler' gguf-info "$test_dir/truncated.gguf"
assemble dup.gguf -DDUPLICATE_NAME=1
expect_error 1 'Falha ao ler' gguf-info "$test_dir/dup.gguf"
assemble type.gguf -DBAD_FILE_TYPE=1
expect_error 1 'Falha ao ler' gguf-info "$test_dir/type.gguf"

assemble empty.gguf -DEMPTY=1
"$ramvex" gguf-info "$test_dir/empty.gguf" > "$test_dir/actual"
printf 'tensor_count=0\n' | cmp - "$test_dir/actual"
assemble long.gguf -DLONG_NAME=1
"$ramvex" gguf-info "$test_dir/long.gguf" > "$test_dir/actual"
printf -v name '%256s' ''
grep -Fxq "general.name=${name// /x}..." "$test_dir/actual"
printf 'RAMVEX: inspeção GGUF, diagnóstico de Qwen3 e falhas conferidos\n'
