%include "gguf.inc"
%include "transformer.inc"

; Pesos emprestados de um único mapeamento GGUF. Começa zerado.
struc DenseModelF32
 .file: resb GgufFile_size
 .block: resb TransformerBlockF32_size
 .vocabulary: resq 1
 .positions: resq 1
 .token_embedding: resq 1
 .position_embedding: resq 1
 .output_weight: resq 1
endstruc
