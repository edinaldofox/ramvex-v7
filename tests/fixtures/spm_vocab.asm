bits 64

%macro string 1+
    dq %%end - %%start
    %%start: db %1
    %%end:
%endmacro

%macro model_metadata 0
    string "tokenizer.ggml.model"
    %ifdef WRONG_MODEL_TYPE
        dd 4, 1
    %else
        dd 8
        %ifdef WRONG_MODEL
            string "gpt2"
        %else
            string "llama"
        %endif
    %endif
%endmacro

%assign pieces 14
%ifdef EMPTY_VOCAB
    %assign pieces 0
%endif

db "GGUF"
dd 3
dq 0
%assign metadata 4
%ifdef MISSING_TYPES
    %assign metadata metadata - 1
%endif
%ifdef DUPLICATE_MODEL
    %assign metadata metadata + 1
%endif
dq metadata

string "tokenizer.ggml.tokens"
dd 9
%ifdef WRONG_TOKENS_KIND
    dd 5
    dq pieces
    times pieces dd 1
%else
    dd 8
    dq pieces
    %if pieces
        string "<unk>"
        string "<s>"
        string "</s>"
        string "▁Olá"
        string "▁mundo"
        %ifdef MALFORMED_BYTE
            string "<0xG3>"
        %else
            string "<0xC3>"
        %endif
        string "<0xA9>"
        string "<0x00>"
        string "▁"
        string "x▁y"
        string "▁▁duplo"
        string "tag"
        string "<unused>"
        dq 0
    %endif
%endif

string "general.architecture"
dd 8
string "llama"

%ifndef MISSING_TYPES
    string "tokenizer.ggml.token_type"
    dd 9
    %ifdef WRONG_TYPES_KIND
        dd 4
    %else
        dd 5
    %endif
    %ifdef WRONG_TYPES_COUNT
        dq 1
        dd 1
    %else
        dq pieces
        %if pieces
            %ifdef WRONG_PIECE_TYPE
                dd 255
            %else
                dd 2
            %endif
            dd 3, 3, 1, 1, 6, 6, 6, 1, 1, 1, 4, 5, 1
        %endif
    %endif
%endif

model_metadata
%ifdef DUPLICATE_MODEL
    model_metadata
%endif
