%include "structures.inc"

; Índice de peças com vistas no GGUF. O mapa tem vida útil própria.
struc SpmVocab
 .arena: resb Arena_size
 .count: resq 1
 .file: resq 1
endstruc

struc SpmSpecialTokens
 .bos: resq 1
 .eos: resq 1
endstruc

struc SpmPiece
 .bytes: resq 1
 .length: resq 1
 .kind: resd 1
 .byte_value: resd 1
endstruc

SPM_TOKEN_NORMAL equ 1
SPM_TOKEN_UNKNOWN equ 2
SPM_TOKEN_CONTROL equ 3
SPM_TOKEN_BYTE equ 6
