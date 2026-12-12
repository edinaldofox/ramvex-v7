bits 64

%ifdef EMPTY
    db "GGUF"
    dd 3
    dq 0, 0
%else

%ifdef Q8_0
    %define QUANTIZED_FIRST
%elifdef Q8_BAD_ROW
    %define QUANTIZED_FIRST
%elifdef Q8_SIZE_OVERFLOW
    %define QUANTIZED_FIRST
%elifdef Q8_OVERLAP
    %define QUANTIZED_FIRST
%endif

%macro string 1
    dq %%end - %%bytes
    %%bytes: db %1
    %%end:
%endmacro

%ifdef DEFAULT_ALIGNMENT
    ALIGNMENT equ 32
    METADATA_COUNT equ 3
%else
    ALIGNMENT equ 24
    %ifdef DUPLICATE_ALIGNMENT
        METADATA_COUNT equ 5
    %else
        METADATA_COUNT equ 4
    %endif
%endif

%ifdef BAD_MAGIC
    db "DATA"
%else
    db "GGUF"
%endif
%ifdef OLD_VERSION
    dd 2
%else
    dd 3
%endif
%ifdef BAD_COUNT
    dq -1
%else
    dq 2
%endif
dq METADATA_COUNT

string "general.architecture"
%ifdef BAD_METADATA_TYPE
    dd 13
%else
    dd 8
%endif
string "llama"

%ifndef DEFAULT_ALIGNMENT
    string "general.alignment"
    dd 4
    %ifdef BAD_ALIGNMENT
        dd 10
    %else
        dd ALIGNMENT
    %endif
    %ifdef DUPLICATE_ALIGNMENT
        string "general.alignment"
        dd 4, ALIGNMENT
    %endif
%endif

string "tokenizer.ggml.tokens"
dd 9, 8
dq 2
string "a"
string "xyz"

string "ramvex.array"
%ifdef DEFAULT_ALIGNMENT
    dd 9, 6
%else
dd 9, 9
dq 1
%ifdef DEEP_ARRAY
    %rep 8
        dd 9
        dq 1
    %endrep
%endif
dd 6
%endif
%ifdef ARRAY_OVERFLOW
    dq 1 << 63
%else
    dq 2
%endif
dd 1.0, 2.0

string "first"
%ifdef BAD_RANK
    dd 5
%else
    dd 2
%endif
%ifdef DIM_OVERFLOW
    dq (1 << 62), 4
%elifdef BYTE_COUNT_OVERFLOW
    dq (1 << 62), 1
%elifdef Q8_BAD_ROW
    dq 16, 2
%elifdef Q8_SIZE_OVERFLOW
    dq 32, (1 << 62)
%elifdef QUANTIZED_FIRST
    dq 32, 1
%else
    dq 2, 3
%endif
%ifdef BAD_DTYPE
    dd 10 ; Q2_K ainda não implementado.
%elifdef QUANTIZED_FIRST
    dd 8
%else
    dd 0
%endif
%ifdef OFFSET_OVERFLOW
    dq 0xfffffffffffffff0
%else
    dq 0
%endif

string "second"
dd 4
dq 1, 1, 2, 1
dd 1
%ifdef OVERLAP
    dq 0
%elifdef Q8_OVERLAP
    dq ALIGNMENT
%elifdef UNALIGNED_OFFSET
    dq 1
%elifdef OUTSIDE_OFFSET
    dq 24 * 100
%elifdef DEFAULT_ALIGNMENT
    dq ALIGNMENT
%else
    dq ALIGNMENT * 2
%endif

times ((ALIGNMENT - (($ - $$) % ALIGNMENT)) % ALIGNMENT) db 0
first_data:
%ifdef QUANTIZED_FIRST
    dw 0x3800
    times 32 db -3
%else
    dd 1.0, 2.0, 3.0, 4.0, 5.0, 6.0
%endif
%ifdef DEFAULT_ALIGNMENT
    times (ALIGNMENT - ($ - first_data)) db 0
%else
    times (ALIGNMENT * 2 - ($ - first_data)) db 0
%endif
dw 0x3c00, 0xc000
%ifdef DEFAULT_ALIGNMENT
    times (ALIGNMENT - 4) db 0
%endif
%endif
