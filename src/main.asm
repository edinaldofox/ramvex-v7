bits 64
default rel
global _start
extern next_token_cli
section .rodata
msg: db "RAMVEX V7: research scaffold", 10
len equ $-msg
next_token_command: db "next-token", 0
next_token_command_len equ $ - next_token_command
section .text
_start:
    cmp qword [rsp], 2
    jb .banner
    lea rdi, [next_token_command]
    mov rsi, [rsp + 16]
    mov ecx, next_token_command_len
    repe cmpsb
    jne .banner

    mov rdi, [rsp + 24]
    lea rsi, [rsp + 32]
    mov rdx, [rsp]
    sub rdx, 3
    jnc .next_token
    xor edx, edx
.next_token:
    call next_token_cli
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
