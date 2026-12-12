bits 64

%macro string 1+
    dq %%end - %%start
    %%start: db %1
    %%end:
%endmacro

PIECES equ 17

db "GGUF"
dd 3
dq 0
%ifdef MISSING_SCORES
    dq 3
%else
    dq 4
%endif

string "tokenizer.ggml.model"
dd 8
string "llama"

string "tokenizer.ggml.tokens"
dd 9, 8
dq PIECES
%ifdef MISSING_MARKER
    string " "
%else
    string "▁"
%endif
string "a"
string "b"
string "c"
string "▁a"
string "ab"
string "bc"
string "▁ab"
string "<0xC3>"
string "<0xA9>"
string "<0xF0>"
string "<0x9F>"
string "<0x98>"
string "<0x80>"
string "<0x0A>"
string "x"
string "▁x"

string "tokenizer.ggml.token_type"
dd 9, 5
dq PIECES
times 8 dd 1
times 7 dd 6
dd 1, 1

%ifndef MISSING_SCORES
    string "tokenizer.ggml.scores"
    dd 9
    %ifdef WRONG_SCORES_KIND
        dd 5
    %else
        dd 6
    %endif
    %ifdef WRONG_SCORES_COUNT
        dq 1
        dd 0.0
    %else
        dq PIECES
        dd -5.0, -6.0, -7.0, -8.0, -1.0
        ; -0 e +0 empatam. Sem o empate, o candidato "bc" vence.
        dd 0x80000000
        %ifdef RIGHT_SCORE
            dd 1.0
        %elifdef NONFINITE_SCORE
            dd 0x7fc00001
        %else
            dd 0.0
        %endif
        dd -3.0
        times 7 dd -1000.0
        dd -9.0, -2.0
    %endif
%endif
