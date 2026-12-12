bits 64
default rel

%include "linux.inc"
%include "structures.inc"

global arena_init:function, arena_destroy:function, arena_alloc:function
global arena_checkpoint:function, arena_commit:function, arena_rollback:function
global arena_commit_prefix:function

section .text

; Todas as chamadas exigem posse exclusiva do descritor. O chamador mantém
; o descritor válido e separado do mapeamento durante toda a sua vida útil.
; Cada função pode alterar registradores voláteis e flags conforme SysV AMD64.

; rdi = descritor zerado, rsi = capacidade em bytes.
; rax = 0 ou -errno. A arena adquire o mapeamento somente no sucesso.
arena_init:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    jne .busy

    push rdi
    mov eax, SYS_mmap
    xor edi, edi
    mov edx, PROT_READ | PROT_WRITE
    mov r10d, MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    syscall
    pop rdi
    cmp rax, -4095
    jae .return

    mov [rdi + Arena.base], rax
    mov [rdi + Arena.capacity], rsi
    mov qword [rdi + Arena.cursor], 0
    mov qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    xor eax, eax
.return:
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = descritor. rax = 0 ou -errno.
; Libera o mapa e invalida todas as alocações no sucesso. O chamador deve
; aguardar consumidores pendentes. Um descritor já zerado é aceito.
arena_destroy:
    test rdi, rdi
    jz .invalid
    mov rsi, [rdi + Arena.capacity]
    test rsi, rsi
    jz .done

    push rdi
    mov eax, SYS_munmap
    mov rdi, [rdi + Arena.base]
    syscall
    pop rdi
    test rax, rax
    jnz .return

    mov [rdi + Arena.base], rax
    mov [rdi + Arena.capacity], rax
    mov [rdi + Arena.cursor], rax
    mov [rdi + Arena.checkpoint], rax
.done:
    xor eax, eax
.return:
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = arena, rsi = tamanho positivo, rdx = alinhamento em potência de dois.
; rax = endereço na arena ou -EINVAL, -EOVERFLOW ou -ENOSPC. O cursor só
; avança no sucesso. O endereço é válido até o rollback que o remove ou destroy.
arena_alloc:
    test rdi, rdi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    je .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    lea rcx, [rdx - 1]
    test rdx, rcx
    jnz .invalid

    ; Arredonda o endereço absoluto para aceitar alinhamentos além da página.
    mov r8, [rdi + Arena.base]
    mov rax, [rdi + Arena.cursor]
    add rax, r8
    jc .overflow
    add rax, rcx
    jc .overflow
    not rcx
    and rax, rcx

    mov r9, rax
    sub r9, r8
    add r9, rsi
    jc .overflow
    cmp r9, [rdi + Arena.capacity]
    ja .full
    mov [rdi + Arena.cursor], r9
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = arena. rax = 0, -EINVAL para arena inativa ou -EBUSY para marca ativa.
; Registra um único checkpoint por arena. O chamador mantém a posse até fechá-lo.
arena_checkpoint:
    test rdi, rdi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    je .invalid
    cmp qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    mov rax, [rdi + Arena.cursor]
    mov [rdi + Arena.checkpoint], rax
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = arena. rax = 0 ou -EINVAL se a arena ou o checkpoint estiver inativo.
; Consome o checkpoint e mantém as alocações válidas.
arena_commit:
    test rdi, rdi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    je .invalid
    cmp qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    je .invalid
    mov qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = arena, rsi = offset final do prefixo a manter. rax = 0 ou -EINVAL.
; O cursor solicitado deve estar entre o checkpoint e o cursor atual.
; Exige posse exclusiva e uma fronteira válida de alocação. O chamador
; encerra o acesso às alocações descartadas antes de consumir o checkpoint.
arena_commit_prefix:
    test rdi, rdi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    je .invalid
    mov rax, [rdi + Arena.checkpoint]
    cmp rax, ARENA_NO_CHECKPOINT
    je .invalid
    cmp rsi, rax
    jb .invalid
    cmp rsi, [rdi + Arena.cursor]
    ja .invalid
    mov [rdi + Arena.cursor], rsi
    mov qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = arena. rax = 0 ou -EINVAL se a arena ou o checkpoint estiver inativo.
; Restaura o cursor e consome a marca. O chamador encerra todo acesso aos
; buffers descartados antes de fazer rollback. Os bytes podem ser reutilizados.
arena_rollback:
    test rdi, rdi
    jz .invalid
    cmp qword [rdi + Arena.capacity], 0
    je .invalid
    mov rax, [rdi + Arena.checkpoint]
    cmp rax, ARENA_NO_CHECKPOINT
    je .invalid
    mov [rdi + Arena.cursor], rax
    mov qword [rdi + Arena.checkpoint], ARENA_NO_CHECKPOINT
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
