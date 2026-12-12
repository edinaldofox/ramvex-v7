bits 64
default rel

%include "linux.inc"
%include "dense_model.inc"

extern dense_model_map_fd, dense_model_unmap, dense_model_next_token
global next_token_cli:function

struc CliFrame
 .model: resb DenseModelF32_size
 .next_token: resq 1
 .decimal: resb 32
endstruc

section .rodata
usage: db "Uso de next-token", 10
    db "ramvex next-token <modelo.gguf> <id> [<id> ...]", 10
usage_len equ $ - usage
bad_model: db "Falha ao abrir um modelo GGUF do perfil ramvex.", 10
bad_model_len equ $ - bad_model
bad_prefix: db "Falha ao calcular o próximo token para o prefixo informado.", 10
bad_prefix_len equ $ - bad_prefix

section .text

; rdi = caminho, rsi = vetor argv gravável, rdx = quantidade de IDs.
; Converte as entradas de argv em uint64_t no mesmo vetor e devolve o status.
next_token_cli:
    test rdx, rdx
    jz .show_usage
    push rbx
    push r12
    push r13
    push r14
    sub rsp, CliFrame_size
    mov rbx, rdx
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d
.id:
    mov rdi, [r13 + r14 * 8]
    call parse_id
    jc .bad_arguments
    mov [r13 + r14 * 8], rax
    inc r14
    cmp r14, rbx
    jb .id

    lea rdi, [rsp + CliFrame.model]
    mov ecx, DenseModelF32_size / 8
    xor eax, eax
    rep stosq
    mov eax, SYS_openat
    mov edi, AT_FDCWD
    mov rsi, r12
    mov edx, O_CLOEXEC | O_NONBLOCK
    xor r10d, r10d
    syscall
    test rax, rax
    js .model_error
    mov r12d, eax
    lea rdi, [rsp + CliFrame.model]
    mov esi, r12d
    call dense_model_map_fd
    mov r14, rax
    mov eax, SYS_close
    mov edi, r12d
    syscall
    or r14, rax
    jnz .release_model_error

    lea rdi, [rsp + CliFrame.model]
    mov rsi, r13
    mov rdx, rbx
    lea rcx, [rsp + CliFrame.next_token]
    call dense_model_next_token
    mov r14, rax
    lea rdi, [rsp + CliFrame.model]
    call dense_model_unmap
    test r14, r14
    jnz .evaluation_error
    test rax, rax
    jnz .model_error

    mov rax, [rsp + CliFrame.next_token]
    lea rsi, [rsp + CliFrame.decimal + 31]
    mov byte [rsi], 10
    mov r8d, 1
    mov ecx, 10
.digit:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    inc r8d
    test rax, rax
    jnz .digit
    mov eax, SYS_write
    mov edi, 1
    mov edx, r8d
    syscall
    cmp rax, rdx
    setne al
    movzx eax, al
    jmp .return

.bad_arguments:
    call .show_usage
    jmp .return
.release_model_error:
    lea rdi, [rsp + CliFrame.model]
    call dense_model_unmap
.model_error:
    lea rsi, [bad_model]
    mov edx, bad_model_len
    jmp .report_error
.evaluation_error:
    lea rsi, [bad_prefix]
    mov edx, bad_prefix_len
.report_error:
    mov eax, SYS_write
    mov edi, 2
    syscall
    mov eax, 1
.return:
    add rsp, CliFrame_size
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.show_usage:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [usage]
    mov edx, usage_len
    syscall
    mov eax, 2
    ret

; rdi = string decimal não vazia. rax = uint64_t. Carry indica erro.
parse_id:
    xor eax, eax
    mov ecx, 10
    cmp byte [rdi], 0
    je .invalid
.digit:
    movzx r8d, byte [rdi]
    test r8d, r8d
    jz .done
    sub r8d, '0'
    cmp r8d, 9
    ja .invalid
    mul rcx
    test rdx, rdx
    jnz .invalid
    add rax, r8
    jc .invalid
    inc rdi
    jmp .digit
.done:
    clc
    ret
.invalid:
    stc
    ret
