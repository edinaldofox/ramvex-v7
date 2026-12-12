bits 64

%include "stories260k.inc"

%macro string 1+
    dq %%end - %%start
    %%start: db %1
    %%end:
%endmacro

%macro uint32 2
    string %1
    dd GGUF_METADATA_UINT32, %2
%endmacro

%macro vector 3
    string %1
    dd 1
    dq %3
    dd GGUF_TENSOR_F32
    dq %2 - tensor_data
%endmacro

%macro matrix 4-5 GGUF_TENSOR_F32
    string %1
    dd 2
    dq %3, %4
    dd %5
    dq %2 - tensor_data
%endmacro

%macro layer_vector 4
    %defstr %%index %1
    %strcat %%name "blk." %%index %2
    vector %%name, %3, %4
%endmacro

%macro layer_matrix 5-6 GGUF_TENSOR_F32
    %defstr %%index %1
    %strcat %%name "blk." %%index %2
    matrix %%name, %3, %4, %5, %6
%endmacro

%macro zeros 2
    align 32, db 0
    %1: times %2 dd 0.0
%endmacro

%macro scales 1
    align 32, db 0
    %1: times STORIES_WIDTH dd 1.0
%endmacro

db "GGUF"
dd GGUF_VERSION
dq 3 + STORIES_LAYERS * 9
%assign metadata_count 9
%ifdef WITH_TOKENIZER
    %assign metadata_count metadata_count + 6
    %ifdef MISSING_EOS
        %assign metadata_count metadata_count - 1
    %endif
    %ifdef DUPLICATE_BOS
        %assign metadata_count metadata_count + 1
    %endif
%endif
dq metadata_count
string "general.architecture"
dd GGUF_METADATA_STRING
string "llama"
uint32 "llama.context_length", STORIES_CONTEXT
uint32 "llama.embedding_length", STORIES_WIDTH
uint32 "llama.feed_forward_length", STORIES_HIDDEN
%ifdef WRONG_HEADS
    uint32 "llama.attention.head_count", 7
%else
    uint32 "llama.attention.head_count", STORIES_HEADS
%endif
uint32 "llama.attention.head_count_kv", STORIES_KV_HEADS
uint32 "llama.block_count", STORIES_LAYERS
uint32 "llama.rope.dimension_count", STORIES_HEAD_WIDTH
string "llama.attention.layer_norm_rms_epsilon"
dd GGUF_METADATA_FLOAT32, 0.00001

%ifdef WITH_TOKENIZER
    %assign vocab STORIES_VOCABULARY
    %ifdef SHORT_VOCAB
        %assign vocab vocab - 1
    %endif
    string "tokenizer.ggml.model"
    dd GGUF_METADATA_STRING
    string "llama"
    string "tokenizer.ggml.tokens"
    dd GGUF_METADATA_ARRAY, GGUF_METADATA_STRING
    dq vocab
    %assign token 0
    %rep vocab
        %if token == 0
            string "▁"
        %elif token == 3
            string "▁a"
        %elif token == 4
            string "a"
        %elif token == 5
            string "▁b"
        %elif token == 6
            string "b"
        %elif token == 7
            string "<0xC3>"
        %elif token == 8
            string "<0xA9>"
        %elif token == 17
            string "<s>"
        %elif token == 29
            string "</s>"
        %else
            dq 0
        %endif
        %assign token token + 1
    %endrep
    string "tokenizer.ggml.token_type"
    dd GGUF_METADATA_ARRAY, GGUF_METADATA_INT32
    dq vocab
    %assign token 0
    %rep vocab
        %if token == 17 || token == 29
            dd 3
        %elif token == 7 || token == 8
            dd 6
        %elif token == 0 || (token >= 3 && token <= 6)
            dd 1
        %else
            dd 5
        %endif
        %assign token token + 1
    %endrep
    string "tokenizer.ggml.scores"
    dd GGUF_METADATA_ARRAY, GGUF_METADATA_FLOAT32
    dq vocab
    times vocab dd 0.0
    uint32 "tokenizer.ggml.bos_token_id", 17
    %ifdef DUPLICATE_BOS
        uint32 "tokenizer.ggml.bos_token_id", 17
    %endif
    %ifndef MISSING_EOS
        %ifdef SAME_EOS
            uint32 "tokenizer.ggml.eos_token_id", 17
        %elifdef NONCONTROL_EOS
            uint32 "tokenizer.ggml.eos_token_id", 5
        %elifdef OUTSIDE_EOS
            uint32 "tokenizer.ggml.eos_token_id", STORIES_VOCABULARY
        %elifdef WRONG_EOS_TYPE
            string "tokenizer.ggml.eos_token_id"
            dd GGUF_METADATA_STRING
            string "29"
        %else
            uint32 "tokenizer.ggml.eos_token_id", 29
        %endif
    %endif
%endif

matrix "token_embd.weight", embedding, STORIES_WIDTH, STORIES_VOCABULARY
vector "output_norm.weight", output_norm, STORIES_WIDTH
%ifdef Q8_OUTPUT
    matrix "output.weight", output, STORIES_WIDTH, STORIES_VOCABULARY, GGUF_TENSOR_Q8_0
%else
    matrix "output.weight", output, STORIES_WIDTH, STORIES_VOCABULARY
%endif
%assign layer 0
%rep STORIES_LAYERS
    %if layer == 0
        %ifdef WRONG_Q_NAME
            layer_matrix layer, ".attn_z.weight", query_%+layer, STORIES_WIDTH, STORIES_WIDTH
        %elifdef WRONG_Q_SHAPE
            layer_matrix layer, ".attn_q.weight", query_%+layer, STORIES_WIDTH / 2, STORIES_WIDTH * 2
        %else
            layer_matrix layer, ".attn_q.weight", query_%+layer, STORIES_WIDTH, STORIES_WIDTH
        %endif
    %else
        layer_matrix layer, ".attn_q.weight", query_%+layer, STORIES_WIDTH, STORIES_WIDTH
    %endif
    %ifdef WRONG_K_TYPE
        layer_matrix layer, ".attn_k.weight", key_%+layer, STORIES_WIDTH, STORIES_KV_WIDTH, GGUF_TENSOR_F16
    %else
        layer_matrix layer, ".attn_k.weight", key_%+layer, STORIES_WIDTH, STORIES_KV_WIDTH
    %endif
    layer_matrix layer, ".attn_v.weight", value_%+layer, STORIES_WIDTH, STORIES_KV_WIDTH
    layer_matrix layer, ".attn_output.weight", attn_out_%+layer, STORIES_WIDTH, STORIES_WIDTH
    layer_vector layer, ".attn_norm.weight", attn_norm_%+layer, STORIES_WIDTH
    layer_matrix layer, ".ffn_gate.weight", gate_%+layer, STORIES_WIDTH, STORIES_HIDDEN
    layer_matrix layer, ".ffn_down.weight", down_%+layer, STORIES_HIDDEN, STORIES_WIDTH
    layer_matrix layer, ".ffn_up.weight", up_%+layer, STORIES_WIDTH, STORIES_HIDDEN
    layer_vector layer, ".ffn_norm.weight", ffn_norm_%+layer, STORIES_WIDTH
    %assign layer layer + 1
%endrep

align 32, db 0
tensor_data:
embedding:
%ifdef WITH_TOKENIZER
    %assign token 0
    %rep STORIES_VOCABULARY
        %if token == 17 || token == 29 || token == 3 || token == 4
            dd 1.0, 0.0, 0.0
        %elif token == 5 || token == 7
            dd 0.0, 1.0, 0.0
        %elif token == 8
            dd 0.0, 0.0, 1.0
        %else
            dd 0.0, 0.0, 0.0
        %endif
        times STORIES_WIDTH - 3 dd 0.0
        %assign token token + 1
    %endrep
%else
    times STORIES_WIDTH dd 0.0
    %rep 2
        dd 1.0
        times STORIES_WIDTH - 1 dd 0.0
    %endrep
    times (STORIES_VOCABULARY - 3) * STORIES_WIDTH dd 0.0
%endif
scales output_norm
%ifdef SHARP_OUTPUT
    %define continuation_weight 16.0
    %define eos_weight 8.0
%else
    %define continuation_weight 1.0
    %define eos_weight 1.0
%endif
output:
%ifdef Q8_OUTPUT
    ; Equivalente ao tensor FP32 da variante WITH_TOKENIZER + LOOP_OUTPUT + SHARP_OUTPUT.
    %assign token 0
    %rep STORIES_VOCABULARY
        dw 0x3c00
        %if token == 5
            db 16, 16
        %elif token == 29
            db 0, 8
        %else
            db 0, 0
        %endif
        times GGUF_Q8_0_BLOCK_ELEMENTS - 2 db 0
        %ifdef Q8_BAD_SCALE
            %if token == STORIES_VOCABULARY - 1
                dw 0x7e00
            %else
                dw 0
            %endif
        %else
            dw 0
        %endif
        times GGUF_Q8_0_BLOCK_ELEMENTS db 0
        %assign token token + 1
    %endrep
%elifdef WITH_TOKENIZER
    %assign token 0
    %rep STORIES_VOCABULARY
        %ifdef BYTE_OUTPUT
            %if token == 7
                dd 1.0, 0.0, 0.0
            %elif token == 8
                dd 0.0, 1.0, 0.0
            %elif token == 29
                dd 0.0, 0.0, 1.0
            %else
                dd 0.0, 0.0, 0.0
            %endif
        %else
            %if token == 5
                %ifdef LOOP_OUTPUT
                    dd continuation_weight, continuation_weight, 0.0
                %else
                    dd continuation_weight, 0.0, 0.0
                %endif
            %elif token == 29
                dd 0.0, eos_weight, 0.0
            %elif token == 6
                %ifdef LATE_FAILURE
                    dd 0.0, 0x7f7fffff, 0.0
                %elifdef PROPOSAL_FAILURE
                    dd 0.0, 0.0, 0x7f7fffff
                %else
                    dd 0.0, 0.0, 0.0
                %endif
            %else
                dd 0.0, 0.0, 0.0
            %endif
        %endif
        times STORIES_WIDTH - 3 dd 0.0
        %assign token token + 1
    %endrep
%else
    times 2 * STORIES_WIDTH dd 0.0
%ifdef NAN_LOGIT
    dd 0x7fc00001
%else
    dd 1.0
%endif
    times (STORIES_VOCABULARY - 2) * STORIES_WIDTH - 1 dd 0.0
%endif

%assign layer 0
%rep STORIES_LAYERS
    zeros query_%+layer, STORIES_WIDTH * STORIES_WIDTH
    zeros key_%+layer, STORIES_WIDTH * STORIES_KV_WIDTH
    zeros value_%+layer, STORIES_WIDTH * STORIES_KV_WIDTH
    zeros attn_out_%+layer, STORIES_WIDTH * STORIES_WIDTH
    scales attn_norm_%+layer
    zeros gate_%+layer, STORIES_HIDDEN * STORIES_WIDTH
    zeros down_%+layer, STORIES_WIDTH * STORIES_HIDDEN
    zeros up_%+layer, STORIES_HIDDEN * STORIES_WIDTH
    scales ffn_norm_%+layer
    %assign layer layer + 1
%endrep
