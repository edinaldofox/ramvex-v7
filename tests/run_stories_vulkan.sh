#!/usr/bin/env bash
set -euo pipefail

cpu=$1
vulkan=$2
linker=$3
shift 3
assembler=("$@")
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT

gpu_notice='Stories260K: logits calculados via Vulkan.'
cpu_notice='Stories260K: projeção na CPU após falha ou indisponibilidade do Vulkan.'
bad_gpu_notice='Não foi possível iniciar a GPU Vulkan solicitada. Confira a lista em gpu-info.'
no_compute_notice='Vulkan: nenhuma GPU com fila compute encontrada. Confira gpu-info --details.'
run_failed_notice='Vulkan: falha durante a projeção já inicializada.'

"${assembler[@]}" -f bin -I include/ -DWITH_TOKENIZER=1 -DLOOP_OUTPUT=1 -DSHARP_OUTPUT=1 \
    -o "$test_dir/loop.gguf" tests/fixtures/stories260k.asm
"${assembler[@]}" -f bin -I include/ -DWITH_TOKENIZER=1 -DSHARP_OUTPUT=1 \
    -o "$test_dir/eos.gguf" tests/fixtures/stories260k.asm
"${assembler[@]}" -f bin -I include/ -DWITH_TOKENIZER=1 -DLATE_FAILURE=1 \
    -o "$test_dir/late.gguf" tests/fixtures/stories260k.asm

compare_gpu() {
    "$cpu" stories-complete "$@" > "$test_dir/expected"
    "$vulkan" stories-complete "$@" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
    cmp "$test_dir/expected" "$test_dir/actual"
    printf '%s\n' "$gpu_notice" | cmp - "$test_dir/diagnostic"
}

model="$test_dir/loop.gguf"
compare_gpu "$model" 20 'b b b b b'
compare_gpu "$model" 20 'b b b b b' --draft-window 8
compare_gpu "$model" 20 'b b b b b' --sample-seed 17 --draft-window auto
compare_gpu "$test_dir/eos.gguf" 4 b
printf -v full_prompt '%127s' ''
compare_gpu "$model" 10 "${full_prompt// /a}"

args=(stories-complete "$model" 14 'b b b b b' --draft-window auto)
"$cpu" "${args[@]}" > "$test_dir/expected" 2> "$test_dir/diagnostic"
test ! -s "$test_dir/diagnostic"
for mode in default auto; do
    backend_args=()
    if [[ $mode == auto ]]; then
        backend_args=(--backend auto)
    fi
    "$vulkan" "${args[@]}" "${backend_args[@]}" > "$test_dir/actual" 2> "$test_dir/diagnostic"
    cmp "$test_dir/expected" "$test_dir/actual"
    printf '%s\n' "$gpu_notice" | cmp - "$test_dir/diagnostic"
    VK_DRIVER_FILES="$test_dir/missing.json" VK_ICD_FILENAMES="$test_dir/missing.json" \
        "$vulkan" "${args[@]}" "${backend_args[@]}" > "$test_dir/actual" 2> "$test_dir/diagnostic"
    cmp "$test_dir/expected" "$test_dir/actual"
    test "$(head -n 1 "$test_dir/diagnostic")" = "$cpu_notice"
    grep -q '^Vulkan: ' "$test_dir/diagnostic"
done
"$cpu" "${args[@]}" --backend auto > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$cpu_notice" 'Vulkan: use o binário ramvex-vulkan para detectar a GPU.' | cmp - "$test_dir/diagnostic"
for executable in "$vulkan" "$cpu"; do
    VK_DRIVER_FILES="$test_dir/missing.json" VK_ICD_FILENAMES="$test_dir/missing.json" \
        "$executable" "${args[@]}" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
    cmp "$test_dir/expected" "$test_dir/actual"
    printf '%s\n' "$cpu_notice" | cmp - "$test_dir/diagnostic"
done
"$vulkan" "${args[@]}" --backend cpu > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
test ! -s "$test_dir/diagnostic"

"${assembler[@]}" -f elf64 -I include/ -DMOCK_NO_COMPUTE_GPU=1 \
    -o "$test_dir/no_compute.o" tests/fixtures/vulkan_devices.asm
"$linker" -shared -z noexecstack -o "$test_dir/no_compute.so" "$test_dir/no_compute.o"
LD_PRELOAD="$test_dir/no_compute.so" "$vulkan" "${args[@]}" > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$cpu_notice" "$no_compute_notice" | cmp - "$test_dir/diagnostic"

"${assembler[@]}" -f elf64 -I include/ -DMOCK_NO_INSTANCE=1 \
    -o "$test_dir/no_instance.o" tests/fixtures/vulkan_devices.asm
"$linker" -shared -z noexecstack -o "$test_dir/no_instance.so" "$test_dir/no_instance.o"
LD_PRELOAD="$test_dir/no_instance.so" "$vulkan" "${args[@]}" --backend cpu \
    > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
test ! -s "$test_dir/diagnostic"

"${assembler[@]}" -f bin -I include/ -o "$test_dir/qwen.gguf" tests/fixtures/gguf_info.asm
"${assembler[@]}" -f bin -I include/ -DF32_TENSOR=1 -o "$test_dir/qwen-f32.gguf" tests/fixtures/gguf_info.asm
for model_type in qwen.gguf qwen-f32.gguf; do
    status=0
    LD_PRELOAD="$test_dir/no_instance.so" "$vulkan" stories-complete "$test_dir/$model_type" 4 'Teste' \
        > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
    test "$status" -eq 1
    test ! -s "$test_dir/actual"
    grep -Fq 'GGUF incompatível' "$test_dir/diagnostic"
done
printf 'RAMVEX: seleção automática Vulkan, fallback e rejeição GGUF antes da GPU conferidos\n'

"${assembler[@]}" -f elf64 -o "$test_dir/timeout.o" tests/fixtures/vulkan_wait_timeout.asm
"$linker" -shared -z noexecstack -o "$test_dir/timeout.so" "$test_dir/timeout.o"
LD_PRELOAD="$test_dir/timeout.so" \
    "$vulkan" "${args[@]}" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$gpu_notice" "$cpu_notice" | cmp - "$test_dir/diagnostic"

LD_PRELOAD="$test_dir/timeout.so" "$vulkan" "${args[@]}" > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$gpu_notice" "$cpu_notice" "$run_failed_notice" | cmp - "$test_dir/diagnostic"

args=(stories-complete "$model" 14 'a b b b b a' --draft-window 8)
"$cpu" "${args[@]}" > "$test_dir/expected"
"${assembler[@]}" -f elf64 -DREQUIRE_BATCH=1 -o "$test_dir/batch_timeout.o" tests/fixtures/vulkan_wait_timeout.asm
"$linker" -shared -z noexecstack -o "$test_dir/batch_timeout.so" "$test_dir/batch_timeout.o"
LD_PRELOAD="$test_dir/batch_timeout.so" \
    "$vulkan" "${args[@]}" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$gpu_notice" "$cpu_notice" | cmp - "$test_dir/diagnostic"

status=0
"$vulkan" stories-complete "$test_dir/late.gguf" 5 a --backend vulkan \
    > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
test "$status" -eq 1
test ! -s "$test_dir/actual"
test -s "$test_dir/diagnostic"

expect_usage() {
    local status=0
    "$vulkan" stories-complete "$model" 1 a "$@" > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
    test "$status" -eq 2
    test ! -s "$test_dir/actual"
    test -s "$test_dir/diagnostic"
}
expect_usage --backend
expect_usage --backend gpu
expect_usage --backend cpu --backend vulkan
expect_usage --backend auto --backend cpu
expect_usage --gpu-index 0
expect_usage --gpu-index 0 --backend cpu
expect_usage --gpu-index 0 --backend vulkan --gpu-index 1
expect_usage --backend vulkan --gpu-index 4294967296
printf 'RAMVEX: cinco continuações Vulkan, fallback e falhas da CLI conferidos\n'

"$vulkan" gpu-info > "$test_dir/devices"
awk -F '\t' 'NR == 1 { found = ($1 == "0" && length($2) > 0) } END { exit !found }' "$test_dir/devices"
"$cpu" stories-complete "$model" 20 'b b b b b' --sample-seed 17 --draft-window auto > "$test_dir/expected"
"$vulkan" stories-complete "$model" 20 'b b b b b' --gpu-index 0 --sample-seed 17 \
    --backend vulkan --draft-window auto > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$gpu_notice" | cmp - "$test_dir/diagnostic"

expect_gpu_failure() {
    local status=0
    "$@" > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
    test "$status" -eq 1
    test ! -s "$test_dir/actual"
}
expect_gpu_failure "$vulkan" stories-complete "$model" 1 a --backend vulkan --gpu-index 4294967295
printf '%s\n' "$bad_gpu_notice" | cmp - "$test_dir/diagnostic"
expect_gpu_failure "$cpu" stories-complete "$model" 1 a --backend vulkan --gpu-index 0
printf '%s\n' "$bad_gpu_notice" | cmp - "$test_dir/diagnostic"

"${assembler[@]}" -f elf64 -I include/ -o "$test_dir/devices.o" tests/fixtures/vulkan_devices.asm
"$linker" -shared -z noexecstack -o "$test_dir/devices.so" "$test_dir/devices.o"
LD_PRELOAD="$test_dir/devices.so" "$vulkan" gpu-info > "$test_dir/devices"
printf '0\tGPU 2\n1\tGPU 4\n' | cmp - "$test_dir/devices"
"$vulkan" gpu-info --details > "$test_dir/details"
awk -F '\t' '
    $1 == "gpu" && $2 == 0 && length($3) && length($4) { gpu = 1 }
    $1 == "heap" && $2 == 0 && $3 == 0 && $4 ~ /^[0-9]+$/ && $5 ~ /^0x[0-9a-f]+$/ { heap = 1 }
    END { exit !(gpu && heap) }
' "$test_dir/details"
LD_PRELOAD="$test_dir/devices.so" "$vulkan" gpu-info --details > "$test_dir/details"
printf 'gpu\t0\tGPU 2\tabcd:1a:0b.3\nheap\t0\t0\t8589934592\t0x00000001\ngpu\t1\tGPU 4\tindisponivel\nheap\t1\t0\t17179869184\t0x00000001\n' \
    | cmp - "$test_dir/details"
"${assembler[@]}" -f elf64 -I include/ -DMOCK_VULKAN_1_0=1 \
    -o "$test_dir/devices10.o" tests/fixtures/vulkan_devices.asm
"$linker" -shared -z noexecstack -o "$test_dir/devices10.so" "$test_dir/devices10.o"
LD_PRELOAD="$test_dir/devices10.so" "$vulkan" gpu-info --details > "$test_dir/details"
printf 'gpu\t0\tGPU 2\tindisponivel\nheap\t0\t0\t8589934592\t0x00000001\ngpu\t1\tGPU 4\tindisponivel\nheap\t1\t0\t17179869184\t0x00000001\n' \
    | cmp - "$test_dir/details"
status=0
"$vulkan" gpu-info --details --extra > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
test "$status" -eq 2
test ! -s "$test_dir/actual"
expect_gpu_failure env LD_PRELOAD="$test_dir/devices.so" \
    "$vulkan" stories-complete "$model" 1 a --backend vulkan --gpu-index 1
printf '%s\n' 'GPU simulada 1 selecionada' "$bad_gpu_notice" | cmp - "$test_dir/diagnostic"
printf 'RAMVEX: PCI, heaps, fallback Vulkan 1.0 e seleção de índices conferidos\n'

"${assembler[@]}" -f bin -I include/ -DWITH_TOKENIZER=1 -DQ8_OUTPUT=1 \
    -o "$test_dir/q8.gguf" tests/fixtures/stories260k.asm
q8_args=(stories-complete "$test_dir/q8.gguf" 14 'b b b b b' --draft-window 8)
"$cpu" "${q8_args[@]}" > "$test_dir/expected"
for selection in default auto explicit; do
    gpu_args=()
    if [[ $selection == auto ]]; then
        gpu_args=(--backend auto --gpu-index 0)
    elif [[ $selection == explicit ]]; then
        gpu_args=(--backend vulkan --gpu-index 0)
    fi
    "$vulkan" "${q8_args[@]}" "${gpu_args[@]}" > "$test_dir/actual" 2> "$test_dir/diagnostic"
    cmp "$test_dir/expected" "$test_dir/actual"
    printf '%s\n' "$gpu_notice" | cmp - "$test_dir/diagnostic"
done
compare_gpu "$test_dir/q8.gguf" 14 'a b b b b a' --draft-window 8
compare_gpu "$test_dir/q8.gguf" 14 'b b b b b' --draft-window auto --sample-seed 17
q8_args=(stories-complete "$test_dir/q8.gguf" 14 'a b b b b a' --draft-window 8)
"$cpu" "${q8_args[@]}" > "$test_dir/expected"
LD_PRELOAD="$test_dir/batch_timeout.so" \
    "$vulkan" "${q8_args[@]}" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$gpu_notice" "$cpu_notice" | cmp - "$test_dir/diagnostic"
VK_DRIVER_FILES="$test_dir/missing.json" VK_ICD_FILENAMES="$test_dir/missing.json" \
    "$vulkan" "${q8_args[@]}" --backend vulkan > "$test_dir/actual" 2> "$test_dir/diagnostic"
cmp "$test_dir/expected" "$test_dir/actual"
printf '%s\n' "$cpu_notice" | cmp - "$test_dir/diagnostic"
"${assembler[@]}" -f bin -I include/ -DWITH_TOKENIZER=1 -DQ8_OUTPUT=1 -DQ8_BAD_SCALE=1 \
    -o "$test_dir/q8-bad.gguf" tests/fixtures/stories260k.asm
status=0
"$vulkan" stories-complete "$test_dir/q8-bad.gguf" 5 a --backend vulkan \
    > "$test_dir/actual" 2> "$test_dir/diagnostic" || status=$?
test "$status" -eq 1
test ! -s "$test_dir/actual"
test -s "$test_dir/diagnostic"
printf 'RAMVEX: Q8_0 em Vulkan, GPU explícita, timeout, ICD ausente e escala inválida conferidos\n'
