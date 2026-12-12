bits 64

%macro string 1
    dq %%end - %%bytes
    %%bytes: db %1
    %%end:
%endmacro

%macro tensor1 3
    string %2
    dd 1
    dq %3
    dd 0
    dq %1 - tensor_data
%endmacro

%macro tensor2 4-5 0
    string %2
    dd 2
    dq %3, %4
    dd %5
    dq %1 - tensor_data
%endmacro

%macro architecture 0
    string "general.architecture"
    dd 8
    %ifdef WRONG_ARCH
        string "llama"
    %else
        string "ramvex"
    %endif
%endmacro

db "GGUF"
dd 3
dq 11
%ifdef MISSING_ARCH
    dq 0
%elifdef DUPLICATE_ARCH
    dq 2
    architecture
    architecture
%else
    dq 1
    architecture
%endif

; A ordem de arquivo difere da tabela de busca do carregador.
%ifdef DUPLICATE_NAME
    tensor2 output, "token_embd.weight", 3, 5
%else
    tensor2 output, "output.weight", 3, 5
%endif
tensor2 token, "token_embd.weight", 3, 5
tensor2 position, "position_embd.weight", 3, 20
tensor1 attention_norm, "blk.0.attn_norm.weight", 3
%ifdef WRONG_DTYPE
    tensor2 wq, "blk.0.attn_q.weight", 3, 3, 1
%else
    tensor2 wq, "blk.0.attn_q.weight", 3, 3
%endif
tensor2 wk, "blk.0.attn_k.weight", 3, 3
tensor2 wv, "blk.0.attn_v.weight", 3, 3
tensor2 wo, "blk.0.attn_output.weight", 3, 3
tensor1 feed_forward_norm, "blk.0.ffn_norm.weight", 3
%ifdef WRONG_SHAPE
    tensor2 w1, "blk.0.ffn_up.weight", 4, 3
%else
    tensor2 w1, "blk.0.ffn_up.weight", 3, 4
%endif
tensor2 w2, "blk.0.ffn_down.weight", 4, 3

align 32, db 0
tensor_data:
output:
%ifdef TIE_HEAD
    times 15 dd 0.0
%elifdef NONFINITE_HEAD
    dd 0x7fc00001
    times 14 dd 0.0
%else
    dd 0.25, 0.5, -0.5
    dd -0.75, 0.25, 0.125
    dd 0.5, -0.375, 0.5
    dd -0.125, -0.5, 0.75
    dd 0.375, 0.625, 0.25
%endif
align 32, db 0
token:
    dd 1.0, -0.5, 0.25
    dd 0.0, 0.0, 0.0
    dd 0.5, 1.0, -0.75
    dd -0.125, 0.25, 0.5
    dd 1.5, -0.875, -0.5
align 32, db 0
position:
%rep 4
    dd 0.0, 0.0, 0.0
    dd 0.25, -0.125, 0.5
    dd -0.375, 0.25, -0.25
    dd 0.125, 0.75, 0.25
    dd -0.5, 0.125, -0.125
%endrep
align 32, db 0
attention_norm:
    dd 1.0, 0.5, 1.25
align 32, db 0
wq:
    dd 0.5, 0.25, -0.125
    dd -0.25, 0.75, 0.25
    dd 0.375, -0.125, 0.5
align 32, db 0
wk:
    dd 0.75, -0.25, 0.125
    dd 0.25, 0.5, -0.375
    dd 0.0, 0.125, 0.5
align 32, db 0
wv:
    dd 0.25, 0.5, 0.125
    dd -0.75, 0.25, 0.5
    dd 0.125, -0.375, 0.75
align 32, db 0
wo:
    dd 0.5, -0.25, 0.25
    dd 0.125, 0.625, -0.25
    dd -0.5, 0.25, 0.5
align 32, db 0
feed_forward_norm:
    dd 0.75, 1.0, 0.5
align 32, db 0
w1:
    dd 0.5, 0.25, -0.125
    dd -0.5, 0.125, 0.375
    dd 0.25, -0.5, 0.5
    dd -0.125, 0.75, 0.25
align 32, db 0
w2:
%ifdef NONFINITE_WEIGHT
    dd 0x7fc00001, 0.125, -0.25, 0.375
%else
    dd 0.5, 0.125, -0.25, 0.375
%endif
    dd -0.25, 0.75, 0.25, -0.125
    dd 0.125, -0.375, 0.625, 0.25
