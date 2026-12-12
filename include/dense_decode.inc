%include "structures.inc"

; Sessão de uma sequência. Começa zerada. O modelo tem vida útil própria.
struc DenseDecodeF32
 .cache: resb KvCache_size
 .workspace: resb Arena_size
 .kernel_scratch: resb Arena_size
 .model: resq 1
 .activation: resq 1
 .logits: resq 1
endstruc
