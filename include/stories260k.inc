%include "gguf.inc"
%include "structures.inc"

STORIES_WIDTH equ 64
STORIES_HIDDEN equ 172
STORIES_HEAD_WIDTH equ 8
STORIES_HEADS equ 8
STORIES_KV_HEADS equ 4
STORIES_KV_WIDTH equ STORIES_KV_HEADS * STORIES_HEAD_WIDTH
STORIES_LAYERS equ 5
STORIES_VOCABULARY equ 512
STORIES_CONTEXT equ 128
STORIES_KV_LAYER_BYTES equ STORIES_KV_WIDTH * 4
STORIES_LOGIT_BYTES equ STORIES_VOCABULARY * 4
STORIES_BATCH_SIZE equ 8
STORIES_WINDOW_AUTO equ -1

struc StoriesLayer
 .attention_norm: resq 1
 .query: resq 1
 .key: resq 1
 .value: resq 1
 .attention_output: resq 1
 .ffn_norm: resq 1
 .gate: resq 1
 .down: resq 1
 .up: resq 1
endstruc

; Índice imutável de pesos emprestados de um GGUF. Começa zerado.
struc StoriesModel
 .file: resb GgufFile_size
 .embedding: resq 1
 .output_norm: resq 1
 .output: resq 1
 .epsilon: resd 1
 .output_dtype: resd 1
 .layers: resb STORIES_LAYERS * StoriesLayer_size
endstruc

; Sessão exclusiva com todas as camadas de um token no mesmo par K/V.
struc StoriesDecode
 .cache: resb KvCache_size
 .workspace: resb Arena_size
 .model: resq 1
 .buffers: resq 1
 .next_token: resq 1
 .output_projection: resq 1
 .cpu_matvec: resq 1
 .cpu_q8_matvec: resq 1
endstruc

STORIES_NO_PREDICTION equ -1

; Descritor emprestado. A rotina recebe descritor, logits, pesos do modelo, ativações
; normalizadas contíguas e contagem de posições. Publica as linhas no sucesso.
struc StoriesOutputProjection
 .routine: resq 1
endstruc

struc StoriesVerification
 .accepted: resq 1
 .next_token: resq 1
endstruc

struc StoriesSampler
 .seed: resq 1
 .logits: resd STORIES_VOCABULARY
endstruc

struc StoriesGenerationStats
 .rounds: resq 1
 .proposed: resq 1
 .accepted: resq 1
 .peak: resq 1
 .fallbacks: resq 1
 .skipped: resq 1
endstruc

struc SampleDecision
 .token: resq 1
 .accepted: resq 1
endstruc
