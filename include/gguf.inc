%ifndef RAMVEX_GGUF_LAYOUT
%define RAMVEX_GGUF_LAYOUT

; Layout usado pelo leitor GGUF v3 little-endian.
GGUF_HEADER_SIZE equ 24
GGUF_VERSION equ 3
GGUF_DEFAULT_ALIGNMENT equ 32
GGUF_METADATA_UINT32 equ 4
GGUF_METADATA_INT32 equ 5
GGUF_METADATA_FLOAT32 equ 6
GGUF_METADATA_STRING equ 8
GGUF_METADATA_ARRAY equ 9
GGUF_METADATA_LAST_TYPE equ 12
GGUF_METADATA_MAX_DEPTH equ 8
GGUF_TENSOR_MAX_DIMS equ 4
GGUF_TENSOR_F32 equ 0
GGUF_TENSOR_F16 equ 1
GGUF_TENSOR_Q4_0 equ 2
GGUF_TENSOR_Q8_0 equ 8
GGUF_TENSOR_Q4_K equ 12
GGUF_TENSOR_Q5_K equ 13
GGUF_TENSOR_Q6_K equ 14
GGUF_TENSOR_BF16 equ 30
GGUF_Q8_0_BLOCK_SHIFT equ 5
GGUF_Q8_0_BLOCK_ELEMENTS equ 1 << GGUF_Q8_0_BLOCK_SHIFT
GGUF_Q4_0_BLOCK_BYTES equ 2 + GGUF_Q8_0_BLOCK_ELEMENTS / 2
GGUF_Q8_0_SCALE_BYTES equ 2
GGUF_Q8_0_BLOCK_BYTES equ GGUF_Q8_0_SCALE_BYTES + GGUF_Q8_0_BLOCK_ELEMENTS
GGUF_K_BLOCK_SHIFT equ 8
GGUF_K_BLOCK_ELEMENTS equ 1 << GGUF_K_BLOCK_SHIFT
GGUF_Q4_K_BLOCK_BYTES equ 144
GGUF_Q5_K_BLOCK_BYTES equ 176
GGUF_Q6_K_BLOCK_BYTES equ 210

; Um descritor zerado representa um arquivo fechado.
struc GgufFile
 .base: resq 1
 .length: resq 1
 .info_offset: resq 1
 .data_offset: resq 1
 .tensor_count: resq 1
 .alignment: resq 1
 .architecture: resq 1
 .architecture_length: resq 1
endstruc

; Vista emprestada do payload do valor. O campo de tipo fica fora da vista.
struc GgufMetadata
 .bytes: resq 1
 .length: resq 1
 .type: resq 1
endstruc

struc GgufTensor
 .name: resq 1
 .name_length: resq 1
 .file_offset: resq 1
 .length: resq 1
 .dims: resq GGUF_TENSOR_MAX_DIMS
 .rank: resd 1
 .dtype: resd 1
endstruc

; Vista de uma matriz validada e emprestada do mapa GGUF.
struc GgufWeight
 .data: resq 1
 .pitch: resq 1
 .rows: resq 1
 .cols: resq 1
 .dtype: resq 1
endstruc

%endif
