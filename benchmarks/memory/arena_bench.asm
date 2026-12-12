bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_alloc, arena_checkpoint, arena_rollback, arena_destroy
global _start

SYS_clock_gettime equ 228
CLOCK_MONOTONIC equ 1
PAGE_SIZE equ 4096
BUFFER_SIZE equ 64 * 1024
BUFFER_COUNT equ 64
CAPACITY equ BUFFER_SIZE * BUFFER_COUNT

%macro finish_phase 1
    call timestamp
    sub rax, r14
    jc fail
    mov [samples + %1 * 8], rax
%endmacro

section .rodata
error_message: db "Falha no benchmark de memória", 10
error_length equ $ - error_message

section .bss
alignb 8
arena: resb Arena_size
buffers: resq BUFFER_COUNT
clock_result: resq 2
samples: resq 3
samples_length equ $ - samples

section .text
_start:
    cmp qword [rsp], 2
    jne fail
    mov rsi, [rsp + 16]
    lea r13, [buffers]
    xor r12d, r12d
    lea r15, [allocate_arena]
    cmp word [rsi], 'a'
    je .reserve
    cmp word [rsi], 'm'
    jne fail
    mov r12d, 1
    lea r15, [allocate_mmap]

.reserve:
    call timestamp
    mov r14, rax
    test r12d, r12d
    jnz .allocate
    lea rdi, [arena]
    mov esi, CAPACITY
    call arena_init
    test rax, rax
    jnz fail
    lea rdi, [arena]
    call arena_checkpoint
    test rax, rax
    jnz fail
.allocate:
    call allocate_buffers
    finish_phase 0

    call timestamp
    mov r14, rax
    mov edi, 1
    call touch_buffers
    finish_phase 1
    mov edi, 1
    call verify_buffers

    call timestamp
    mov r14, rax
    test r12d, r12d
    jnz .reuse
    lea rdi, [arena]
    call arena_rollback
    test rax, rax
    jnz fail
    call allocate_buffers
.reuse:
    mov edi, 65
    call touch_buffers
    finish_phase 2
    mov edi, 65
    call verify_buffers

    test r12d, r12d
    jnz .unmap_buffers
    lea rdi, [arena]
    call arena_destroy
    test rax, rax
    jnz fail
    jmp .print
.unmap_buffers:
    xor ebx, ebx
.unmap_next:
    mov eax, SYS_munmap
    mov rdi, [r13 + rbx * 8]
    mov esi, BUFFER_SIZE
    syscall
    test rax, rax
    jnz fail
    inc ebx
    cmp ebx, BUFFER_COUNT
    jb .unmap_next
.print:
    mov eax, SYS_write
    mov edi, 1
    lea rsi, [samples]
    mov edx, samples_length
    syscall
    cmp rax, samples_length
    jne fail
    xor edi, edi
    jmp exit

; Guarda em r13 os buffers devolvidos pelo alocador selecionado em r15.
allocate_buffers:
    push rbx
    xor ebx, ebx
.next:
    call r15
    test rax, rax
    js fail
    mov [r13 + rbx * 8], rax
    inc ebx
    cmp ebx, BUFFER_COUNT
    jb .next
    pop rbx
    ret

allocate_arena:
    lea rdi, [arena]
    mov esi, BUFFER_SIZE
    mov edx, PAGE_SIZE
    jmp arena_alloc

allocate_mmap:
    mov eax, SYS_mmap
    xor edi, edi
    mov esi, BUFFER_SIZE
    mov edx, PROT_READ | PROT_WRITE
    mov r10d, MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    syscall
    ret

; r13 aponta para a lista. O padrão de cada buffer é edi + seu índice.
touch_buffers:
    xor ecx, ecx
.buffer:
    mov rsi, [r13 + rcx * 8]
    lea rdx, [rsi + BUFFER_SIZE]
    lea eax, [rdi + rcx]
.page:
    mov [rsi], al
    add rsi, PAGE_SIZE
    cmp rsi, rdx
    jb .page
    inc ecx
    cmp ecx, BUFFER_COUNT
    jb .buffer
    ret

; Confere alinhamento e todos os bytes escritos fora do trecho cronometrado.
verify_buffers:
    xor ecx, ecx
.buffer:
    mov rsi, [r13 + rcx * 8]
    test rsi, PAGE_SIZE - 1
    jnz fail
    lea rdx, [rsi + BUFFER_SIZE]
    lea eax, [rdi + rcx]
.page:
    cmp [rsi], al
    jne fail
    add rsi, PAGE_SIZE
    cmp rsi, rdx
    jb .page
    inc ecx
    cmp ecx, BUFFER_COUNT
    jb .buffer
    ret

timestamp:
    mov eax, SYS_clock_gettime
    mov edi, CLOCK_MONOTONIC
    lea rsi, [clock_result]
    syscall
    test rax, rax
    jnz fail
    imul rax, [clock_result], 1000000000
    add rax, [clock_result + 8]
    ret

fail:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [error_message]
    mov edx, error_length
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall
