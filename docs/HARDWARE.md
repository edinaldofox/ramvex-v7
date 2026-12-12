# Hardware e alternativas
RX6600 em plataforma PCIe 3.0 x8: limite nominal 7,88 GB/s. Xeon atual tem 16 pistas principais; bifurcação x8/x8 depende da placa/BIOS. Switch PEX8747 permite expansão mas não aumenta uplink. EPYC SP3 7002/7003: até 128 pistas PCIe 4.0 e oito canais DDR4; verificar placa. Dual Xeon NUMA exige medir acessos remotos. Memória unificada (Strix Halo, DGX Spark) reduz cópias, mas disputa banda; ARM exigiria port. FPGA com RAM/HBM, PIM, CXL, NVLink e cluster são linhas futuras, não requisitos. Nenhuma compra recomendada antes de medir hardware atual.

## Máquina de inferência multi-GPU

A configuração de referência usa um AMD EPYC 9355P com placa-mãe SP5 comercial, DDR5 ECC e duas GPUs PCIe com espaço para expansão a quatro. O host tem 128 pistas PCIe 5.0 e 12 canais DDR5. A plataforma e os risers determinam as pistas disponíveis por slot. O Supermicro AS-2015HS-TNR com placa revisão 2.x é um exemplo de chassi que suporta EPYC 9005 e até quatro GPUs de largura dupla. [AMD EPYC 9355P](https://www.amd.com/en/products/processors/server/epyc/9005-series/amd-epyc-9355p.html) · [Supermicro AS-2015HS-TNR](https://www.supermicro.com/en/products/system/datasheet/as-2015hs-tnr)

Use `lspci -tv` e `lspci -vv` para conferir a topologia e o estado de cada enlace. O [inventário Vulkan](../src/compute/gpu/vulkan/README.md) permite identificar o índice da GPU que será usada por cada sessão. O [roadmap](ROADMAP.md#validação-da-f6) registra as etapas para repartir camadas e medir várias GPUs no mesmo nó.

## Host validado em 12/12/2026

O Ryzen 7 5825U expôs uma Radeon integrada em `0000:04:00.0`. `lspci -Dnn` mostrou AMD Barcelo `1002:15e7`, `/sys/class/drm/renderD128/device` apontou para o mesmo endereço, e `gpu-info --details` listou a GPU como AMD Radeon Graphics (RADV RENOIR).

O Vulkan informou um heap de 5.681.725.440 bytes com flags `0x00000000` e um heap local de 11.363.459.072 bytes com flags `0x00000001`. O Linux reportou 536.870.912 bytes (512 MiB) em `mem_info_vram_total`. Na Radeon integrada, parte da memória disponível à GPU vem da RAM compartilhada. [Inventário e cópia Vulkan](../src/compute/gpu/vulkan/README.md) · [Propriedades de memória Vulkan](https://docs.vulkan.org/guide/latest/memory_allocation.html)
