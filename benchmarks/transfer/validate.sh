#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || -z $1 ]]; then
    printf 'Uso: bash benchmarks/transfer/validate.sh <trecho do nome da GPU> [diretório de build]\n' >&2
    exit 2
fi

expected=$1
build=${2:-build}
script_dir=$(dirname -- "${BASH_SOURCE[0]}")
inventory=$("$build/ramvex-vulkan" gpu-info --details)
if [[ -z $inventory ]]; then
    printf 'RAMVEX: nenhum dispositivo Vulkan do tipo GPU com fila compute. Confira vulkaninfo --summary.\n' >&2
    exit 1
fi
printf '%s\n' "$inventory" >&2
mapfile -t matches < <(awk -F '\t' -v expected="$expected" '
    $1 == "gpu" && index(tolower($3), tolower(expected)) { print $2 "\t" $3 }
' <<< "$inventory")
if [[ ${#matches[@]} -ne 1 ]]; then
    printf 'RAMVEX: esperado um dispositivo Vulkan para "%s", encontrados %d.\n' "$expected" "${#matches[@]}" >&2
    exit 1
fi
IFS=$'\t' read -r index name <<< "${matches[0]}"
label="GPU Vulkan: $name"

test_output=$("$build/vulkan_transfer_test" "$index")
printf '%s\n' "$test_output" >&2
if ! grep -Fxq -- "$label" <<< "$test_output"; then
    printf 'RAMVEX: o teste de transferência abriu outro dispositivo Vulkan.\n' >&2
    exit 1
fi

tmp=$(mktemp -d)
trap 'rm -f -- "$tmp/samples.csv" "$tmp/device.log"; rmdir -- "$tmp"' EXIT
if ! bash "$script_dir/run.sh" --fence "$build/vulkan_copy_bench" "$index" > "$tmp/samples.csv" 2> "$tmp/device.log"; then
    cat "$tmp/device.log" >&2
    exit 1
fi
cat "$tmp/device.log" >&2
if ! grep -Fxq -- "$label" "$tmp/device.log"; then
    printf 'RAMVEX: o benchmark abriu outro dispositivo Vulkan.\n' >&2
    exit 1
fi
cat "$tmp/samples.csv"
