%ifndef RAMVEX_QWEN3
%define RAMVEX_QWEN3

%include "gguf.inc"
%include "structures.inc"
%include "cpu_row_pool.inc"

struc Qwen3Layer
 .attn_norm: resq 1
 .query: resb GgufWeight_size
 .key: resb GgufWeight_size
 .value: resb GgufWeight_size
 .query_norm: resq 1
 .key_norm: resq 1
 .attn_out: resb GgufWeight_size
 .ffn_norm: resq 1
 .gate: resb GgufWeight_size
 .up: resb GgufWeight_size
 .down: resb GgufWeight_size
endstruc

struc Qwen3Model
 .file: resb GgufFile_size
 .arena: resb Arena_size
 .layers: resq 1
 .width: resq 1
 .hidden: resq 1
 .depth: resq 1
 .context: resq 1
 .heads: resq 1
 .kv_heads: resq 1
 .head_dim: resq 1
 .query_width: resq 1
 .kv_width: resq 1
 .groups: resq 1
 .kv_bytes: resq 1
 .vocab: resq 1
 .epsilon: resd 1
 .theta: resd 1
 .embedding: resb GgufWeight_size
 .out_norm: resq 1
 .output: resb GgufWeight_size
endstruc

struc Qwen3LayerProjections
 .gate: resq 1
 .up: resq 1
 .down: resq 1
 .gate_up: resq 1
 .attn_out: resq 1
endstruc

struc Qwen3Session
 .model: resq 1
 .arena: resb Arena_size
 .cache: resb KvCache_size
 .zero_kv: resq 1
 .act: resq 1
 .norm: resq 1
 .result: resq 1
 .query: resq 1
 .attended: resq 1
 .gate: resq 1
 .up: resq 1
 .row: resq 1
 .logits: resq 1
 .rotation: resq 1
 .output_projection: resq 1
 .last_layer: resb Qwen3LayerProjections_size
 .weight_matvec: resq 1
 .weight_matvec_pair: resq 1
 .key_pair: resq 1
 .value_pair: resq 1
 .row_pool: resb CpuRowPool_size
endstruc

%endif
