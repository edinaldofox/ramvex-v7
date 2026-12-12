; Layout usado pelo leitor GGUF v3 little-endian.
GGUF_HEADER_SIZE equ 24
GGUF_VERSION equ 3
GGUF_DEFAULT_ALIGNMENT equ 32
GGUF_METADATA_UINT32 equ 4
GGUF_METADATA_STRING equ 8
GGUF_METADATA_ARRAY equ 9
GGUF_METADATA_LAST_TYPE equ 12
GGUF_METADATA_MAX_DEPTH equ 8
GGUF_TENSOR_MAX_DIMS equ 4
GGUF_TENSOR_F32 equ 0
GGUF_TENSOR_F16 equ 1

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

struc GgufTensor
 .name: resq 1
 .name_length: resq 1
 .file_offset: resq 1
 .length: resq 1
 .dims: resq GGUF_TENSOR_MAX_DIMS
 .rank: resd 1
 .dtype: resd 1
endstruc
