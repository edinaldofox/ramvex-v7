%ifndef RAMVEX_STRUCTURES
%define RAMVEX_STRUCTURES

; Descritor da arena. Deve começar zerado e ter posse exclusiva.
struc Arena
 .base: resq 1
 .capacity: resq 1
 .cursor: resq 1
 .checkpoint: resq 1
endstruc

ARENA_NO_CHECKPOINT equ -1

; Cache KV de uma sequência e camada. O descritor começa zerado.
struc KvCache
 .arena: resb Arena_size
 .vector_bytes: resq 1
 .vector_stride: resq 1
 .block_tokens: resq 1
 .token_capacity: resq 1
 .token_count: resq 1
 .pending_count: resq 1
endstruc

; Vista de um token confirmado. Os ponteiros são emprestados do cache.
struc KvEntry
 .key: resq 1
 .value: resq 1
 .length: resq 1
endstruc

KV_VECTOR_ALIGNMENT equ 16

; Contrato preliminar de computação.
struc ComputeTask
 .opcode: resd 1
 .device_id: resd 1
 .tensor_a: resq 1
 .tensor_b: resq 1
 .tensor_out: resq 1
 .rows: resq 1
 .cols: resq 1
 .inner: resq 1
 .batch: resd 1
 .dtype: resd 1
 .dependency: resq 1
 .completion: resq 1
endstruc

%endif
