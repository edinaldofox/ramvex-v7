bits 64
default rel

extern dlsym
global vkWaitForFences:function
%ifdef REQUIRE_BATCH
global vkCmdDispatch:function
%endif
%ifdef REQUIRE_BATCHED_COPY
global vkCmdCopyBuffer:function
%endif
%ifndef TIMEOUT_CALL
%define TIMEOUT_CALL 2
%endif
%ifndef WAIT_ERROR
%define WAIT_ERROR 2
%endif

section .rodata
symbol: db "vkWaitForFences", 0
%ifdef REQUIRE_BATCH
dispatch_symbol: db "vkCmdDispatch", 0
%endif
%ifdef REQUIRE_BATCHED_COPY
copy_symbol: db "vkCmdCopyBuffer", 0
%endif

section .bss
calls: resd 1
%ifdef ALLOW_OTHER_FENCE
alignb 8
failed_fence: resq 1
%endif
%ifdef REQUIRE_BATCH
dispatches: resd 1
%endif
%ifdef REQUIRE_BATCHED_COPY
copies: resd 1
%endif

section .text
; O timeout deixa uma submissão pendente. As outras projeções podem
; continuar usando a mesma fila com fences distintas.
vkWaitForFences:
%ifdef ALLOW_OTHER_FENCE
    cmp esi, 1
    jne .unexpected
    mov rax, [rdx]
    cmp rax, [failed_fence]
    je .unexpected
%endif
    inc dword [calls]
    cmp dword [calls], TIMEOUT_CALL
    je .timeout
%ifndef ALLOW_OTHER_FENCE
    ja .unexpected
%endif
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    mov rdi, -1
    lea rsi, [symbol]
    call dlsym wrt ..plt
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz .unexpected
    jmp rax
.timeout:
%ifdef REQUIRE_BATCHED_COPY
    cmp dword [copies], 2
    jb .unexpected
%endif
%ifdef ALLOW_OTHER_FENCE
    mov [failed_fence], rax
%endif
    mov eax, WAIT_ERROR
    ret
.unexpected:
    mov eax, 231                     ; exit_group inclui threads do driver
    mov edi, 77
    syscall

%ifdef REQUIRE_BATCHED_COPY
; Exige várias cópias gravadas antes da primeira espera de transferência.
vkCmdCopyBuffer:
    inc dword [copies]
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    mov rdi, -1
    lea rsi, [copy_symbol]
    call dlsym wrt ..plt
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz vkWaitForFences.unexpected
    jmp rax
%endif

%ifdef REQUIRE_BATCH
; O segundo despacho deve abranger mais de uma posição antes do timeout.
vkCmdDispatch:
    inc dword [dispatches]
    cmp dword [dispatches], 2
    jne .forward
    cmp edx, 2
    jb vkWaitForFences.unexpected
.forward:
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp, 8
    mov rdi, -1
    lea rsi, [dispatch_symbol]
    call dlsym wrt ..plt
    add rsp, 8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz vkWaitForFences.unexpected
    jmp rax
%endif
