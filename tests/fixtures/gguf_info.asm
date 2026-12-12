bits 64
%include "gguf.inc"

%macro string 1+
    dq %%end - %%start
    %%start: db %1
    %%end:
%endmacro

%macro string_metadata 2+
    string %1
    dd GGUF_METADATA_STRING
    string %2
%endmacro

db "GGUF"
dd GGUF_VERSION
%ifdef EMPTY
    dq 0, 0
%else
    dq 1
    %ifdef DUPLICATE_NAME
        dq 7
    %else
        dq 6
    %endif
    string_metadata "general.architecture", "qwen3"
    %ifdef LONG_NAME
        string "general.name"
        dd GGUF_METADATA_STRING
        dq 300
        times 300 db 'x'
    %else
        string_metadata "general.name", "Qwen3", 9, "teste"
    %endif
    %ifdef DUPLICATE_NAME
        string_metadata "general.name", "Outro nome"
    %endif
    string_metadata "general.size_label", "0.6B"
    string "general.file_type"
    %ifdef BAD_FILE_TYPE
        dd GGUF_METADATA_INT32, 15
    %elifdef F32_TENSOR
        dd GGUF_METADATA_UINT32, 0
    %else
        dd GGUF_METADATA_UINT32, 15
    %endif
    string_metadata "tokenizer.ggml.model", "gpt2"
    string_metadata "tokenizer.ggml.pre", "qwen2"

    string "output.weight"
    dd 2
    %ifdef F32_TENSOR
        dq 1, 1
        dd GGUF_TENSOR_F32
    %else
        dq 256, 1
        dd GGUF_TENSOR_Q4_K
    %endif
    dq 0
    align GGUF_DEFAULT_ALIGNMENT, db 0
    %ifdef F32_TENSOR
        dd 0.0
    %else
        times 144 db 0
    %endif
%endif
