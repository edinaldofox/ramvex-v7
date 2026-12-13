%ifndef RAMVEX_QWEN3_GPU
%define RAMVEX_QWEN3_GPU

%include "vulkan_matvec.inc"

QGPU_LANES equ 32
QGPU_ARGMAX_GROUPS equ 32           ; grupos × lanes = passo de 1024 no shader
QGPU_ARGMAX_PARALLEL_MIN equ 8192
QGPU_PAIR_MIN_ROWS equ 64
QGPU_PAIR_MAX_COLS equ QGPU_LANES
QGPU_ROPE_TABLE_MIN_LAYERS equ 4
QGPU_ROPE_TABLE_MIN_DIM equ 128
QGPU_SCORE_TILE equ 64
QGPU_SCORE_INDIRECT_MIN equ 1024
QGPU_READBACK equ 8
QGPU_CONTROL equ 8
QGPU_HEADER equ QGPU_READBACK + QGPU_CONTROL
QGPU_WAIT_NS equ 5000000000

QGPU_EMBED equ 0
QGPU_MATVEC equ 1
QGPU_NORM equ 2
QGPU_SCORES equ 3
QGPU_ATTEND equ 4
QGPU_RESIDUAL equ 5
QGPU_SWIGLU equ 6
QGPU_ARGMAX equ 7
QGPU_SOFTMAX equ 8
QGPU_ACCUMULATE equ 9
QGPU_CACHE_APPEND equ 10
QGPU_TILE_SCORES equ 11
QGPU_TILE_ATTEND equ 12
QGPU_ARGMAX_MERGE equ 13
QGPU_MATVEC_PAIR equ 14
QGPU_NORM_CACHED equ 15

; A ABI de push constants corresponde a qwen3_full.spvasm.
struc Qwen3GpuJob
 .op: resd 1
 .dst: resd 1
 .src: resd 1
 .weights: resd 1
 .row_base: resd 1 ; primeira linha de embedding ou posição de cache
 .rows: resd 1
 .cols: resd 1
 .arg: resd 1
 .pitch: resd 1
 .dtype: resd 1
 .cache_stride: resd 1
 .cache_positions: resd 1
 .attention_state: resd 1
 .padding: resd 1
endstruc

struc Qwen3GpuWeights
 .source: resq 1
 .bytes: resq 1
 .buffer: resb VulkanTransferBuffer_size
 .descriptor: resq 1
endstruc

struc Qwen3GpuCache
 .buffer: resb VulkanTransferBuffer_size
 .descriptor: resq 1
 .positions: resd 1
 .value_words: resd 1
endstruc

; Uma sessão residente mantém dois comandos reutilizáveis e uma única fence.
; As fatias do segundo buffer são indexadas em palavras de 32 bits.
struc Qwen3Gpu
 .compute: resb VulkanMatvec_size
 .model: resq 1
 .weight_arena: resb Arena_size
 .weights: resq 1
 .weight_count: resd 1
 .local_weights: resd 1
 .kv_arena: resb Arena_size
 .kv_groups: resq 1
 .kv_count: resd 1
 .kv_group_layers: resd 1
 .kv_pages: resd 1
 .kv_page_positions: resd 1
 .flush_head: resq 1
 .prefill_command: resq 1
 .capacity: resd 1
 .confirmed: resd 1
 .act: resd 1
 .norm: resd 1
 .result: resd 1
 .query_raw: resd 1
 .query: resd 1
 .key_raw: resd 1
 .attended: resd 1
 .scores: resd 1
 .gate: resd 1
 .up: resd 1
 .logits: resd 1
 .score_positions: resd 1
 .indirect_scores: resq 1
endstruc

%endif
