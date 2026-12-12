bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "cpu_row_pool.inc"

extern arena_init, arena_alloc, arena_destroy, cpu_detect_features
global cpu_row_pool_init:function, cpu_row_pool_project:function, cpu_row_pool_destroy:function

PAGE_BYTES equ 4096
STACK_BYTES equ 64 * 1024
WORKER_FLAGS equ CLONE_VM | CLONE_FS | CLONE_FILES | CLONE_SIGHAND | CLONE_THREAD | CLONE_SYSVSEM | CLONE_PARENT_SETTID | CLONE_CHILD_CLEARTID

struc RowWorker
 .pool: resq 1
 .weight: resb GgufWeight_size
 .output_offset: resq 1
 .row: resq 1
 .pair: resq 1
 .scratch: resb Arena_size
 .status: resq 1
 .tid: resd 1
endstruc
WORKER_STRIDE equ (RowWorker_size + 63) & -64

struc InitFrame
 .row_bytes: resq 1
 .pair_bytes: resq 1
 .scratch_bytes: resq 1
 .saved_mask: resq 1
endstruc

section .rodata
mxcsr_default: dd 0x1f80
worker_signal_mask: dq -1

section .text

; rdi = pool zerado, rsi = total de threads incluindo chamador,
; rdx = máximo de colunas e de linhas em pares, rcx = máximo de linhas.
; Dimensões da sessão são uint32. Um worker possui arena e pilha próprias.
; Só o chamador inicia, submete ou encerra trabalho. rax = 0 ou -errno.
cpu_row_pool_init:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + CpuRowPool.storage + Arena.capacity], 0
    jne .busy
    test rsi, rsi
    jz .invalid
    cmp rsi, CPU_ROW_MAX_THREADS
    ja .invalid
    test rdx, rdx
    jz .invalid
    test rcx, rcx
    jz .invalid
    mov eax, 0xffffffff
    cmp rdx, rax
    ja .overflow
    cmp rcx, rax
    ja .overflow
    cmp rsi, 1
    jne .allocate
    xor eax, eax
    ret
.allocate:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, InitFrame_size
    mov rbx, rdi
    mov r12, rsi
    lea rax, [rdx * 4]
    mov [rsp + InitFrame.row_bytes], rax

    ; O maior intervalo tem ceil(linhas / threads) linhas. Cada posição
    ; em par usa esse limite com a geometria das projeções internas.
    lea rax, [rdx + r12 - 1]
    xor edx, edx
    div r12
    shl rax, 3
    mov [rsp + InitFrame.pair_bytes], rax
    lea rax, [rcx + r12 - 1]
    xor edx, edx
    div r12
    lea rax, [rax * 4 + 16]
    mov [rsp + InitFrame.scratch_bytes], rax
    add rax, [rsp + InitFrame.row_bytes]
    add rax, [rsp + InitFrame.pair_bytes]
    mov r15, rax
    ; Inclui espaço de alinhamento e uma página de guarda por pilha.
    lea rsi, [rax + WORKER_STRIDE + 63 + STACK_BYTES + 2 * PAGE_BYTES]
    imul rsi, r12
    call arena_init
    test rax, rax
    jnz .return
    mov rdi, rbx
    imul rsi, r12, WORKER_STRIDE
    mov edx, 64
    call arena_alloc
    test rax, rax
    js .release
    mov [rbx + CpuRowPool.workers], rax
    mov r13, rax
    mov [rbx + CpuRowPool.threads], r12d
    lea eax, [r12d - 1]
    mov [rbx + CpuRowPool.pending], eax
    call cpu_detect_features
    mov [rbx + CpuRowPool.features], eax
    ; Workers NASM herdam o bloqueio de sinais assíncronos. O chamador
    ; recupera sua máscara assim que todas as threads foram criadas.
    mov edi, SIG_BLOCK
    lea rsi, [worker_signal_mask]
    lea rdx, [rsp + InitFrame.saved_mask]
    mov r10d, 8
    mov eax, SYS_rt_sigprocmask
    syscall
    test rax, rax
    jnz .release
    xor r14d, r14d
.worker:
    mov [r13 + RowWorker.pool], rbx
    mov rdi, rbx
    mov rsi, r15
    mov edx, 64
    call arena_alloc
    test rax, rax
    js .release_after_mask
    mov [r13 + RowWorker.row], rax
    add rax, [rsp + InitFrame.row_bytes]
    mov [r13 + RowWorker.pair], rax
    add rax, [rsp + InitFrame.pair_bytes]
    mov [r13 + RowWorker.scratch + Arena.base], rax
    mov rax, [rsp + InitFrame.scratch_bytes]
    mov [r13 + RowWorker.scratch + Arena.capacity], rax
    mov qword [r13 + RowWorker.scratch + Arena.checkpoint], ARENA_NO_CHECKPOINT
    test r14, r14
    jz .next_worker

    mov rdi, rbx
    mov esi, STACK_BYTES + PAGE_BYTES
    mov edx, PAGE_BYTES
    call arena_alloc
    test rax, rax
    js .release_after_mask
    mov rdi, rax
    mov esi, PAGE_BYTES
    mov edx, PROT_NONE
    mov eax, SYS_mprotect
    syscall
    test rax, rax
    jnz .release_after_mask
    lea rsi, [rdi + STACK_BYTES + PAGE_BYTES]
    mov edi, WORKER_FLAGS
    lea rdx, [r13 + RowWorker.tid]
    mov r10, rdx
    xor r8d, r8d
    mov eax, SYS_clone
    syscall
    test rax, rax
    js .release_after_mask
    jz worker_start
.next_worker:
    add r13, WORKER_STRIDE
    inc r14
    cmp r14, r12
    jb .worker
    lea rsi, [rsp + InitFrame.saved_mask]
    call restore_mask
    test rax, rax
    jnz .release
    call wait_pending
    xor eax, eax
.return:
    add rsp, InitFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.release_after_mask:
    mov r14, rax
    lea rsi, [rsp + InitFrame.saved_mask]
    call restore_mask
    test rax, rax
    cmovz rax, r14
.release:
    mov r15, rax
    mov rdi, rbx
    call cpu_row_pool_destroy
    test rax, rax
    cmovz rax, r15
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

restore_mask:
    mov edi, SIG_SETMASK
    xor edx, edx
    mov r10d, 8
    mov eax, SYS_rt_sigprocmask
    syscall
    ret

; Entrada direta do clone, com rsp alinhado e sem retorno ao pai.
; rbx = pool, r13 = worker. Usa somente kernels NASM e syscalls.
worker_start:
    ldmxcsr [mxcsr_default]
    call cpu_detect_features
    lock and [rbx + CpuRowPool.features], eax
    call finish_work
    xor r12d, r12d
.wait:
    mov edx, [rbx + CpuRowPool.epoch]
    cmp edx, r12d
    jne .published
    lea rdi, [rbx + CpuRowPool.epoch]
    call wait_private
    jmp .wait
.published:
    cmp dword [rbx + CpuRowPool.stopping], 0
    jne .exit
    mov r12d, edx
    mov rdi, r13
    call run_worker
    call finish_work
    jmp .wait
.exit:
    xor edi, edi
    mov eax, SYS_exit
    syscall
    ud2

; rbx = pool. O controlador só libera as entradas após o último resultado.
finish_work:
    lock dec dword [rbx + CpuRowPool.pending]
    jnz .done
    lea rdi, [rbx + CpuRowPool.pending]
    mov edx, 1
    jmp wake_private
.done:
    ret

wait_private:
    mov esi, FUTEX_WAIT | FUTEX_PRIVATE_FLAG
    xor r10d, r10d
    mov eax, SYS_futex
    syscall
    ret

wake_private:
    mov esi, FUTEX_WAKE | FUTEX_PRIVATE_FLAG
    mov eax, SYS_futex
    syscall
    ret

; rbx = pool. Releitura também cobre EAGAIN, EINTR e acordadas espúrias.
wait_pending:
    sub rsp, 8
.check:
    mov edx, [rbx + CpuRowPool.pending]
    test edx, edx
    jz .done
    lea rdi, [rbx + CpuRowPool.pending]
    call wait_private
    jmp .check
.done:
    add rsp, 8
    ret

publish_work:
    inc dword [rbx + CpuRowPool.epoch]
    lea rdi, [rbx + CpuRowPool.epoch]
    mov edx, 0x7fffffff
    jmp wake_private

; rdi = pool inicializado, rsi = saída privada, rdx = matriz validada,
; rcx = ativação, r8 = kernel selecionado, r9 = 1 ou 2 posições contíguas.
; A matriz cabe na geometria do pool e possui pelo menos uma linha por worker.
; Cada worker recebe linhas exclusivas. Um erro só retorna após todos terminarem.
cpu_row_pool_project:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov [rbx + CpuRowPool.output], rsi
    mov [rbx + CpuRowPool.input], rcx
    mov [rbx + CpuRowPool.kernel], r8
    mov r12, rdx
    mov r13, [rbx + CpuRowPool.workers]
    mov r14d, [rbx + CpuRowPool.threads]
    mov rax, [r12 + GgufWeight.rows]
    lea rcx, [rax * 4]
    xor edx, edx
    cmp r9d, 2
    cmovne rcx, rdx
    mov [rbx + CpuRowPool.pair_stride], rcx
    div r14
    mov r15, rax
    mov r10, rdx
    xor r8d, r8d
.partition:
    xor eax, eax
    test r10, r10
    setnz al
    sub r10, rax
    add rax, r15
    mov [r13 + RowWorker.weight + GgufWeight.rows], rax
    lea rdx, [r8 * 4]
    mov [r13 + RowWorker.output_offset], rdx
    mov rdx, [r12 + GgufWeight.pitch]
    mov [r13 + RowWorker.weight + GgufWeight.pitch], rdx
    imul rdx, r8
    add rdx, [r12 + GgufWeight.data]
    mov [r13 + RowWorker.weight + GgufWeight.data], rdx
    mov rdx, [r12 + GgufWeight.cols]
    mov [r13 + RowWorker.weight + GgufWeight.cols], rdx
    mov rdx, [r12 + GgufWeight.dtype]
    mov [r13 + RowWorker.weight + GgufWeight.dtype], rdx
    add r8, rax
    add r13, WORKER_STRIDE
    dec r14
    jnz .partition

    mov eax, [rbx + CpuRowPool.threads]
    dec eax
    mov [rbx + CpuRowPool.pending], eax
    call publish_work
    mov r13, [rbx + CpuRowPool.workers]
    mov rdi, r13
    call run_worker
    call wait_pending

    mov r14d, [rbx + CpuRowPool.threads]
.status:
    mov rax, [r13 + RowWorker.status]
    test rax, rax
    jnz .return
    add r13, WORKER_STRIDE
    dec r14
    jnz .status
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = worker com uma vista de linhas e todo o temporário privado.
run_worker:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rbx + RowWorker.pool]
    mov r13, [r12 + CpuRowPool.output]
    add r13, [rbx + RowWorker.output_offset]
    mov rsi, r13
    cmp qword [r12 + CpuRowPool.pair_stride], 0
    cmovne rsi, [rbx + RowWorker.pair]
    lea rdi, [rbx + RowWorker.scratch]
    lea rdx, [rbx + RowWorker.weight]
    mov rcx, [r12 + CpuRowPool.input]
    mov r8, [rbx + RowWorker.row]
    call [r12 + CpuRowPool.kernel]
    mov [rbx + RowWorker.status], rax
    test rax, rax
    jnz .return
    cmp qword [r12 + CpuRowPool.pair_stride], 0
    je .return
    mov rsi, [rbx + RowWorker.pair]
    mov rdi, r13
    mov rcx, [rbx + RowWorker.weight + GgufWeight.rows]
    rep movsd
    mov rdi, r13
    add rdi, [r12 + CpuRowPool.pair_stride]
    mov rcx, [rbx + RowWorker.weight + GgufWeight.rows]
    rep movsd
.return:
    pop r13
    pop r12
    pop rbx
    ret

; rdi = pool inativo ou sem trabalho pendente. Espera CLONE_CHILD_CLEARTID
; de cada thread antes de recuperar pilhas, temporários e descritores.
cpu_row_pool_destroy:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, [rbx + CpuRowPool.threads]
    test r12d, r12d
    jz .unmap
    mov dword [rbx + CpuRowPool.stopping], 1
    call publish_work
    mov r13, [rbx + CpuRowPool.workers]
.join:
    lea rdi, [r13 + RowWorker.tid]
    mov edx, [rdi]
    test edx, edx
    jz .next
    mov esi, FUTEX_WAIT ; a notificação de saída vem do kernel
    xor r10d, r10d
    mov eax, SYS_futex
    syscall
    jmp .join
.next:
    add r13, WORKER_STRIDE
    dec r12
    jnz .join
.unmap:
    mov rdi, rbx
    call arena_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov ecx, CpuRowPool_size / 8
    rep stosq
.return:
    pop r13
    pop r12
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
