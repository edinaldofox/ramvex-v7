# Cópia e espera da fence na Radeon integrada

O controle físico desta sprint foi a AMD Radeon Graphics (RADV RENOIR) em `0000:04:00.0`, com controlador AMD Barcelo `1002:15e7` e driver `amdgpu`. O RAMVEX abriu o índice Vulkan 0 para as verificações e para as 160 amostras. A GTX 1650 permanece pendente no WSL. [Amostras brutas da Radeon](vulkan-fence-radeon-2026-12-12.csv)

| Tamanho | Submissão, mediana | Espera da fence, mediana / p95 | Restante da coleta, mediana | Ida e volta, mediana / p95 |
| --- | ---: | ---: | ---: | ---: |
| 4 KiB | 17,863 µs | 26,499 / 35,075 µs | 16,100 µs | 62,771 / 77,464 µs |
| 64 KiB | 22,396 µs | 118,875 / 142,935 µs | 283,710 µs | 429,775 / 448,650 µs |
| 1 MiB | 152,953 µs | 452,341 / 840,225 µs | 4,712 ms | 5,375 / 6,176 ms |
| 16 MiB | 2,322 ms | 2,875 / 6,054 ms | 116,426 ms | 122,627 / 135,006 ms |

Foram quatro tamanhos, três aquecimentos e 40 amostras por tamanho. O p95 é a 38ª observação ordenada. Todas as amostras foram verificadas byte a byte. `submit_ns` inclui a cópia para o mapa de upload, flush, gravação e submissão. `fence_ns` mede o tempo de parede dentro de `vkWaitForFences`, com uma chamada por coleta. Parte da execução do dispositivo pode ocorrer antes de começar a espera. O restante da coleta é calculado por amostra com `collect_ns - fence_ns`, incluindo invalidação, cópia para o destino e custo da instrumentação. Os tempos medem duas alocações `HOST_VISIBLE` e uma fila no caminho real do runtime. A vazão física PCIe e os timestamps do dispositivo ficaram fora desta medição.

O teste de sincronização com `vulkan_transfer_test t 0` observou ao menos um timeout com espera de zero, verificou que a faixa em voo continuava ocupada, preservou o destino e coletou o resultado após a fence. A camada `VK_LAYER_KHRONOS_validation` foi carregada no Compose com validação de sincronização habilitada. O log do teste terminou sem erros de validação. A coleta cronometrada rodou sem essa camada.

O host usou Linux `7.0.0-44-generic`, Ryzen 7 5825U, CPU lógica 2 com política `performance`, Mesa 25.2.8 e loader Vulkan 1.3.275. A temperatura `k10temp` antes e depois foi de 86,0 °C e 88,1 °C. O build usou NASM 2.16.01 e GNU ld 2.42. A revisão base era `2c69c77` com alterações locais da Sprint 38. O SHA-256 de `vulkan_copy_bench` foi `bc1ff9194ebb7f8fa5b0584c401c4f04eca7cb37aae63e3c2e61224e77a68dba`.

```bash
make -s -j4 BUILD_DIR=build/sprint38 'NASM=nasm -w+error' vulkan \
  build/sprint38/vulkan_transfer_test build/sprint38/vulkan_copy_bench
taskset -c 2 bash benchmarks/transfer/validate.sh Radeon build/sprint38
```

O controle negativo limitou o loader a `/usr/share/vulkan/icd.d/lvp_icd.json`. O log do loader exibiu `llvmpipe`, `gpu-info --details` retornou lista vazia e o verificador não emitiu amostras. O mesmo verificador, com `GTX 1650` como alvo na enumeração normal do host, recusou executar o benchmark. [Diagnóstico no WSL](../../src/compute/gpu/vulkan/README.md#verificar-uma-gpu-no-wsl)
