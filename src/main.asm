bits 64
default rel
global _start
extern inference_cli
extern tokenizer_cli
extern stories_text_cli
extern stories_verify_cli
extern cpu_info_cli
extern gguf_info_cli
extern qwen3_generate_cli
%ifdef RAMVEX_WITH_VULKAN
extern gpu_info_cli
%endif
section .rodata
msg: db "RAMVEX V7: research scaffold", 10
len equ $-msg
unknown_command: db "Comando desconhecido. Use ramvex gguf-info <modelo.gguf> para inspecionar o arquivo.", 10
unknown_command_len equ $ - unknown_command
next_token_command: db "next-token", 0
next_token_command_len equ $ - next_token_command
generate_command: db "generate", 0
generate_command_len equ $ - generate_command
stories_command: db "stories-generate", 0
stories_command_len equ $ - stories_command
stories_text_command: db "stories-complete", 0
stories_text_command_len equ $ - stories_text_command
stories_verify_command: db "stories-verify", 0
stories_verify_command_len equ $ - stories_verify_command
detokenize_command: db "detokenize", 0
detokenize_command_len equ $ - detokenize_command
tokenize_command: db "tokenize", 0
tokenize_command_len equ $ - tokenize_command
cpu_info_command: db "cpu-info", 0
cpu_info_command_len equ $ - cpu_info_command
gguf_info_command: db "gguf-info", 0
gguf_info_command_len equ $ - gguf_info_command
qwen3_command: db "qwen3-generate", 0
qwen3_command_len equ $ - qwen3_command
%ifdef RAMVEX_WITH_VULKAN
gpu_info_command: db "gpu-info", 0
gpu_info_command_len equ $ - gpu_info_command
%endif
section .text
_start:
    cmp qword [rsp], 2
    jb .banner
    lea rdi, [next_token_command]
    mov rsi, [rsp + 16]
    mov ecx, next_token_command_len
    repe cmpsb
    je .next_token
    lea rdi, [generate_command]
    mov rsi, [rsp + 16]
    mov ecx, generate_command_len
    repe cmpsb
    je .generate
    lea rdi, [stories_command]
    mov rsi, [rsp + 16]
    mov ecx, stories_command_len
    repe cmpsb
    je .stories
    lea rdi, [detokenize_command]
    mov rsi, [rsp + 16]
    mov ecx, detokenize_command_len
    repe cmpsb
    je .detokenize
    lea rdi, [tokenize_command]
    mov rsi, [rsp + 16]
    mov ecx, tokenize_command_len
    repe cmpsb
    je .tokenize_mode
    lea rdi, [stories_text_command]
    mov rsi, [rsp + 16]
    mov ecx, stories_text_command_len
    repe cmpsb
    je .stories_text
    lea rdi, [stories_verify_command]
    mov rsi, [rsp + 16]
    mov ecx, stories_verify_command_len
    repe cmpsb
    je .stories_verify
    lea rdi, [cpu_info_command]
    mov rsi, [rsp + 16]
    mov ecx, cpu_info_command_len
    repe cmpsb
    je .cpu_info
    lea rdi, [gguf_info_command]
    mov rsi, [rsp + 16]
    mov ecx, gguf_info_command_len
    repe cmpsb
    je .gguf_info
    lea rdi, [qwen3_command]
    mov rsi, [rsp + 16]
    mov ecx, qwen3_command_len
    repe cmpsb
    je .qwen3
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [gpu_info_command]
    mov rsi, [rsp + 16]
    mov ecx, gpu_info_command_len
    repe cmpsb
    je .gpu_info
%endif
    mov eax, 1
    mov edi, 2
    lea rsi, [unknown_command]
    mov edx, unknown_command_len
    syscall
    mov edi, 2
    jmp .exit
.gguf_info:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call gguf_info_cli
    jmp .return_status
.qwen3:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call qwen3_generate_cli
    jmp .return_status
.cpu_info:
    mov rsi, [rsp]
    sub rsi, 2
    call cpu_info_cli
    jmp .return_status
%ifdef RAMVEX_WITH_VULKAN
.gpu_info:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call gpu_info_cli
    jmp .return_status
%endif
.stories_verify:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call stories_verify_cli
    jmp .return_status
.stories_text:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call stories_text_cli
    jmp .return_status
.tokenize_mode:
    mov edx, 1
    jmp .tokenizer
.detokenize:
    xor edx, edx
.tokenizer:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call tokenizer_cli
    jmp .return_status
.generate:
    mov edx, 1
    jmp .inference
.stories:
    mov edx, 2
    jmp .inference
.next_token:
    xor edx, edx
.inference:
    lea rdi, [rsp + 24]
    mov rsi, [rsp]
    sub rsi, 2
    call inference_cli
.return_status:
    mov edi, eax
    jmp .exit
.banner:
    mov eax, 1
    mov edi, 1
    lea rsi, [msg]
    mov edx, len
    syscall
    cmp rax, len
    jne .fail
    xor edi, edi
    jmp .exit
.fail:
    mov edi, 1
.exit:
    mov eax, 60
    syscall
