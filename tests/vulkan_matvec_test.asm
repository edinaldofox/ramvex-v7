bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "structures.inc"
%include "vulkan_matvec.inc"

extern vk_matvec_init, vk_matvec_submit, vk_matvec_collect, vk_matvec_destroy
extern vk_matvec_init_q8_0
extern vk_matvec_init_sized_on_device
extern vk_matvec_bind_matrix, vk_matvec_submit_bound
extern vk_matvec_bind_matrix_pair
extern vk_matvec_submit_bound_batch
extern vkFlushMappedMemoryRanges
extern arena_init, arena_destroy, matvec_f32_scalar
global _start

MAX_ROWS equ 512
MAX_COLS equ 64
CAPACITY equ (MAX_ROWS + 1) * MAX_COLS * 4
WAIT_NS equ 5000000000
GUARD equ 0x5a5a5a5a
WIDE_ROWS equ 151936
WIDE_BYTES equ WIDE_ROWS * 4
BF16_TILE_ROWS equ 33
BF16_TILE_COLS equ 35
BF16_TILE_WEIGHTS equ BF16_TILE_ROWS * BF16_TILE_COLS

%macro set_case 1
    section .rodata
    %%message: db "Falha no matvec Vulkan em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro expect 1
    cmp rax, %1
    jne fail
%endmacro

%macro context 0
    lea rdi, [gpu]
%endmacro

%macro submit_args 2
    context
    lea rsi, [matrix]
    lea rdx, [vector]
    mov rcx, %1
    mov r8, %2
%endmacro

%macro submit 2
    submit_args %1, %2
    call vk_matvec_submit
%endmacro

%macro collect 2
    context
    lea rsi, [actual]
    mov rdx, %1
    mov rcx, %2
    call vk_matvec_collect
%endmacro

%macro bind_matrix 2
    context
    lea rsi, [matrix]
    mov rdx, %1
    mov rcx, %2
    call vk_matvec_bind_matrix
%endmacro

%macro submit_bound 0
    context
    lea rsi, [vector]
    call vk_matvec_submit_bound
%endmacro

%macro submit_batch 1
    context
    lea rsi, [vector]
    mov rdx, %1
    call vk_matvec_submit_bound_batch
%endmacro

%macro bind_q8_pair_args 1
    context
    lea rsi, [q8_matrix]
    lea rdx, [q8_second_matrix]
    mov rcx, %1
    mov r8d, GGUF_Q8_0_BLOCK_ELEMENTS
%endmacro

%macro bind_bf16_tile_pair 0
    context
    lea rsi, [bf16_tile]
    lea rdx, [bf16_tile + BF16_TILE_WEIGHTS * 2]
    mov ecx, BF16_TILE_ROWS
    mov r8d, BF16_TILE_COLS
    call vk_matvec_bind_matrix_pair
%endmacro

%macro check_k_projection 6
    ; Usa a coluna zero e duas posições com sinais diferentes.
    context
    mov esi, ((%2 + 3) & -4) + 2 * GGUF_K_BLOCK_ELEMENTS * 4
    mov edx, 8
    xor ecx, ecx
    mov r8d, %1
    call vk_matvec_init_sized_on_device
    expect 0
    submit_args 1, GGUF_K_BLOCK_ELEMENTS / 2
    lea rsi, [%3]
    call vk_matvec_submit
    expect -EINVAL
    submit_args 1, GGUF_K_BLOCK_ELEMENTS
    mov rsi, -%2
    call vk_matvec_submit
    expect -EOVERFLOW
    submit_args 1, GGUF_K_BLOCK_ELEMENTS
    lea rsi, [%3]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], %5
    jne fail
    context
    lea rsi, [%3]
    mov edx, 1
    mov ecx, GGUF_K_BLOCK_ELEMENTS
    call vk_matvec_bind_matrix
    expect 0
    submit_batch 3
    expect -ENOSPC
    submit_batch 2
    expect 0
    submit_bound
    expect -EBUSY
    collect 8, WAIT_NS
    expect 0
    cmp dword [actual], %5
    jne fail
    cmp dword [actual + 4], %6
    jne fail

    ; Uma escala inválida invalida o vínculo antes de qualquer despacho.
    mov word [%3 + %4], 0x7e00
    context
    lea rsi, [%3]
    mov edx, 1
    mov ecx, GGUF_K_BLOCK_ELEMENTS
    call vk_matvec_bind_matrix
    expect -ERANGE
    submit_bound
    expect -ENOENT
    context
    call vk_matvec_destroy
    expect 0
    call check_released
%endmacro

%macro check_half_projection 3
    context
    mov esi, 20 + 2 * 3 * 4
    mov edx, 2 * 3 * 4
    xor ecx, ecx
    mov r8d, %1
    call vk_matvec_init_sized_on_device
    expect 0
    mov dword [vector], __float32__(2.0)
    mov dword [vector + 4], __float32__(3.0)
    mov dword [vector + 8], __float32__(1.0)
    mov dword [vector + 12], __float32__(-1.0)
    mov dword [vector + 16], __float32__(4.0)
    mov dword [vector + 20], __float32__(2.0)
    submit_args -1, 3
    lea rsi, [%2]
    call vk_matvec_submit
    expect -EOVERFLOW
    submit_args 6, 3
    lea rsi, [%2]
    call vk_matvec_submit
    expect -ENOSPC
    submit_args 3, 3
    lea rsi, [%2]
    call vk_matvec_submit
    expect 0
    collect 12, WAIT_NS
    expect 0
    lea rsi, [half_expected]
    lea rdi, [actual]
    mov ecx, 3
    repe cmpsd
    jne fail

    ; Três linhas de três pesos deixam dois bytes de preenchimento no fim.
    context
    lea rsi, [%2]
    mov edx, 3
    mov ecx, 3
    call vk_matvec_bind_matrix
    expect 0
    submit_batch 3
    expect -ENOSPC
    submit_batch 2
    expect 0
    submit_bound
    expect -EBUSY
    collect 24, WAIT_NS
    expect 0
    lea rsi, [half_expected]
    lea rdi, [actual]
    mov ecx, 6
    repe cmpsd
    jne fail

    ; A segunda matriz começa na metade superior de uma palavra do mapa.
    context
    lea rsi, [%2]
    lea rdx, [%2 + 6]
    mov ecx, 1
    mov r8d, 3
    call vk_matvec_bind_matrix_pair
    expect 0
    submit_bound
    expect 0
    collect 8, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(7.0)
    jne fail
    cmp dword [actual + 4], __float32__(-2.0)
    jne fail
    mov dword [vector + 4], 0x7f7fffff
    submit_bound
    expect 0
    collect 8, WAIT_NS
    expect -ERANGE
    cmp dword [actual], __float32__(7.0)
    jne fail
    cmp dword [actual + 4], __float32__(-2.0)
    jne fail

    mov word [%2 + 10], %3
    context
    lea rsi, [%2]
    lea rdx, [%2 + 6]
    mov ecx, 1
    mov r8d, 3
    call vk_matvec_bind_matrix_pair
    expect -ERANGE
    submit_bound
    expect -ENOENT
    submit_args 3, 3
    lea rsi, [%2]
    call vk_matvec_submit
    expect -ERANGE
    context
    call vk_matvec_destroy
    expect 0
    call check_released
%endmacro

section .rodata
align 8
shapes: dd 1, 1, 1, 17, 63, 9, 64, 3, 65, 7, 129, 31, 512, 64, 37, 33
shapes_end:
scale: dd 0.01
passed: db "RAMVEX: oito produtos matriz-vetor Vulkan iguais à referência escalar", 10
passed_len equ $ - passed
resident_passed: db "RAMVEX: reuso da matriz com duas ativações, reenvio e falhas conferidos", 10
resident_passed_len equ $ - resident_passed
batch_passed: db "RAMVEX: quatro ativações em um despacho com ordem, limites e saída atômica conferidos", 10
batch_passed_len equ $ - batch_passed
batch_expected: dd 2.0, 4.0, 6.0, 8.0
q8_passed: db "RAMVEX: matriz Q8_0 residente, preenchimento, lote e falhas conferidos", 10
q8_passed_len equ $ - q8_passed
q4_0_passed: db "RAMVEX: Q4_0 com nibbles, origem desalinhada, preenchimento e lote conferidos", 10
q4_0_passed_len equ $ - q4_0_passed
align 4
q4_0_expected: dd 3.0, 8.0, 0x35800000, 11.5, 19.0, 0x35000000
half_expected: dd 7.0, -2.0, 0x34000000, 5.0, -2.5, 0xb3800000
half_passed: db "RAMVEX: F16 e BF16 com dimensões ímpares, lotes, pares e rejeição de não finitos", 10
half_passed_len equ $ - half_passed
align 4
bf16_tile_vectors:
    dd 1.0
    times BF16_TILE_COLS - 2 dd 0.0
    dd -2.0
    times BF16_TILE_COLS dd 1.0
bf16_tile_passed: db "RAMVEX: BF16 por colunas com blocos completos, duas caudas e duas matrizes", 10
bf16_tile_passed_len equ $ - bf16_tile_passed
wide_passed: db "RAMVEX: 151936 logits em Q8_0 com despacho em X/Z e mapas de tamanhos distintos", 10
wide_passed_len equ $ - wide_passed
k_passed: db "RAMVEX: blocos Q4_K, Q5_K e Q6_K, dimensão, lotes e escalas inválidas conferidos", 10
k_passed_len equ $ - k_passed
pair_passed: db "RAMVEX: duas matrizes Q8_0 no mesmo despacho, sem padding entre elas", 10
pair_passed_len equ $ - pair_passed
timeout: db "RAMVEX: timeout preservou a faixa em voo e a saída", 10
timeout_len equ $ - timeout
failure_passed: db "RAMVEX: falha de alocação e limpeza do contexto Vulkan conferidas", 10
failure_passed_len equ $ - failure_passed

section .data
align 4
    db 0
q8_matrix:
    dw 0x3800
    db 1
    times GGUF_Q8_0_BLOCK_ELEMENTS - 2 db 0
    db -128
q4_k_matrix:
    dw 0x3400, 0x3800 ; d = 0,25, dmin = 0,5
    db 3, 0, 0, 0, 2
    times 7 db 0
    db 9
    times 127 db 0
align 4, db 0
    db 0
q5_k_matrix:
    dw 0x3400, 0x3800
    db 3, 0, 0, 0x40, 2, 0, 0, 0x80, 0, 0, 0, 0x32
    db 1
    times 30 db 0
    db 0x80 ; quinto bit do primeiro e do último grupo
    db 9
    times 126 db 0
    db 0x40
q6_k_matrix:
    db 13
    times 127 db 0
    db 2
    times 63 db 0
    db -3
    times 15 db 0
    dw 0x8001 ; d = -2^-24
q8_second_matrix:
    dw 0x3c00
    db 3
    times GGUF_Q8_0_BLOCK_ELEMENTS - 1 db 0
align 4, db 0
    db 0
q4_0_matrix:
    dw 0x3800
    db 0xf0
    times GGUF_Q8_0_BLOCK_ELEMENTS / 2 - 1 db 0x88
    dw 0xbc00
    db 0x1e
    times GGUF_Q8_0_BLOCK_ELEMENTS / 2 - 1 db 0x88
    dw 0x8001
    db 0x08
    times GGUF_Q8_0_BLOCK_ELEMENTS / 2 - 1 db 0x88
align 4, db 0
    db 0
f16_matrix:
    dw 0x3c00, 0x4000, 0xbc00, 0x3800, 0xc000, 0x4200, 0x0001, 0, 0
    db 0, 0
bf16_matrix:
    dw 0x3f80, 0x4000, 0xbf80, 0x3f00, 0xc000, 0x4040, 0x3380, 0, 0
bf16_large: dw 0x7c00 ; 2^121 em BF16, infinito em F16
bf16_subnormal: dw 0x0001 ; 2^-133

section .bss
alignb 8
gpu: resb VulkanMatvec_size
arena: resb Arena_size
matrix: resd MAX_ROWS * MAX_COLS
vector: resd 2 * GGUF_K_BLOCK_ELEMENTS
actual: resd MAX_ROWS + 1
expected: resd MAX_ROWS
wide_matrix: resb WIDE_ROWS * GGUF_Q8_0_BLOCK_BYTES
alignb 4
wide_actual: resd WIDE_ROWS + 1
observed_timeout: resb 1
alignb 4
    resb 1
bf16_tile: resw 2 * BF16_TILE_WEIGHTS

section .text
_start:
    set_case "argumentos"
    cmp qword [rsp], 1
    je .init
    cmp qword [rsp], 2
    jne fail
    mov rax, [rsp + 16]
    cmp word [rax], 'm'
    jne fail
    jmp .allocation_failure
.init:
    set_case "inicialização e coleta sem submissão"
    context
    mov esi, 7
    call vk_matvec_init
    expect -EINVAL
    context
    mov esi, VKT_MAX_CAPACITY + 4
    call vk_matvec_init
    expect -ENOSPC
    context
    mov esi, CAPACITY
    call vk_matvec_init
    expect 0
    context
    mov esi, CAPACITY
    call vk_matvec_init
    expect -EBUSY
    collect 4, 0
    expect -ENOENT
    lea rdi, [arena]
    mov esi, MAX_ROWS * 4 + 16
    call arena_init
    expect 0

    set_case "validação de dimensões e operandos"
    submit 0, 1
    expect -EINVAL
    submit 1, 0
    expect -EINVAL
    submit -1, 2
    expect -EOVERFLOW
    submit MAX_ROWS + 1, MAX_COLS
    expect -ENOSPC
    submit_args 1, 1
    inc rsi
    call vk_matvec_submit
    expect -EINVAL
    submit_args 1, 1
    mov rdx, -4
    call vk_matvec_submit
    expect -EOVERFLOW
    mov r15d, [gpu + VulkanMatvec.max_groups]
    mov dword [gpu + VulkanMatvec.max_groups], 1
    submit 65, 1
    expect -ENOSPC
    mov [gpu + VulkanMatvec.max_groups], r15d

    set_case "entradas não finitas e overflow FP32"
    mov dword [matrix], 0x7fc00001
    mov dword [vector], __float32__(1.0)
    submit 1, 1
    expect -ERANGE
    mov dword [matrix], __float32__(1.0)
    mov dword [vector], 0x7f800000
    submit 1, 1
    expect -ERANGE
    mov dword [matrix], 0x7f7fffff
    mov dword [vector], __float32__(2.0)
    mov dword [actual], GUARD
    submit 1, 1
    expect 0
    collect 4, WAIT_NS
    expect -ERANGE
    cmp dword [actual], GUARD
    jne fail
    collect 4, 0
    expect -ENOENT

    lea r15, [shapes]
.compare:
    set_case "referência CPU e submissão"
    mov r12d, [r15]
    mov r13d, [r15 + 4]
    lea r14, [r12 * 4]
    lea rdi, [matrix]
    mov ecx, r12d
    imul ecx, r13d
    mov edx, r13d
    call fill_values
    lea rdi, [vector]
    mov ecx, r13d
    mov edx, r12d
    call fill_values

    lea rdi, [arena]
    lea rsi, [expected]
    lea rdx, [matrix]
    lea rcx, [vector]
    mov r8, r12
    mov r9, r13
    call matvec_f32_scalar
    expect 0
    lea rdi, [actual]
    mov ecx, MAX_ROWS + 1
    mov eax, GUARD
    rep stosd
    call set_gpu_guard
    expect 0
    submit r12, r13
    expect 0
    mov dword [matrix], 0x7fc00001
    mov dword [vector], 0x7fc00001
    submit r12, r13
    expect -EBUSY

    set_case "coleta, timeout e limites da saída"
    lea rdi, [gpu]
    lea rsi, [actual + 1]
    mov rdx, r14
    xor ecx, ecx
    call vk_matvec_collect
    expect -EINVAL
    lea rdx, [r14 - 1]
    collect rdx, 0
    expect -ENOSPC
    lea rsi, [actual]
    call check_guard
    collect r14, 0
    test rax, rax
    jz .output
    expect VK_TIMEOUT
    mov byte [observed_timeout], 1
    cmp [gpu + VulkanTransfer.pending_length], r14
    jne fail
    lea rsi, [actual]
    call check_guard
    collect r14, WAIT_NS
    expect 0
.output:
    set_case "comparação byte a byte"
    lea rsi, [expected]
    lea rdi, [actual]
    mov rcx, r12
    repe cmpsd
    jne fail
    mov rsi, rdi
    call check_guard
    mov rdx, [gpu + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    cmp dword [rdx + r14], GUARD
    jne fail
    collect r14, 0
    expect -ENOENT
    add r15, 8
    lea rax, [shapes_end]
    cmp r15, rax
    jb .compare

    set_case "matriz retida e alinhamento do flush da ativação"
    submit_bound
    expect -ENOENT
    lea rdi, [matrix]
    mov ecx, 65
    mov eax, __float32__(2.0)
    rep stosd
    bind_matrix 65, 1
    expect 0
    bind_matrix 0, 1
    expect -EINVAL
    ; O vetor começa no byte 260, depois de uma matriz de 65 linhas.
    mov dword [matrix], 0x7fc00001
    mov dword [vector], 0x7fc00001
    submit_bound
    expect -ERANGE
    mov dword [vector], __float32__(3.0)
    submit_bound
    expect 0
    cmp dword [gpu + VulkanMatvec.recorded_positions], 1
    jne fail
    bind_matrix 65, 1
    expect -EBUSY
    submit_bound
    expect -EBUSY
    collect 65 * 4, WAIT_NS
    expect 0
    mov eax, __float32__(6.0)
    call check_bound_result
    mov dword [vector], __float32__(4.0)
    submit_bound
    expect 0
    collect 65 * 4, WAIT_NS
    expect 0
    mov eax, __float32__(8.0)
    call check_bound_result

    set_case "invalidação depois de cópia incompleta ou reenvio"
    mov dword [matrix], __float32__(2.0)
    mov dword [matrix + 4], 0x7fc00001
    bind_matrix 65, 1
    expect -ERANGE
    cmp dword [gpu + VulkanMatvec.recorded_positions], 0
    jne fail
    submit_bound
    expect -ENOENT
    mov dword [matrix + 4], __float32__(2.0)
    bind_matrix 65, 1
    expect 0
    submit 65, 1
    expect 0
    collect 65 * 4, WAIT_NS
    expect 0
    submit_bound
    expect -ENOENT
    lea rsi, [resident_passed]
    mov edx, resident_passed_len
    call write_stdout

    set_case "limites do lote residente"
    bind_matrix MAX_ROWS, MAX_COLS
    expect 0
    submit_batch 2
    expect -ENOSPC
    bind_matrix 65, 1
    expect 0
    submit_batch 0
    expect -EINVAL
    submit_batch 9
    expect -ENOSPC
    mov r15d, [gpu + VulkanMatvec.max_groups_y]
    mov dword [gpu + VulkanMatvec.max_groups_y], 1
    submit_batch 2
    expect -ENOSPC
    mov [gpu + VulkanMatvec.max_groups_y], r15d
    mov r15, [gpu + VulkanTransfer.download_capacity]
    mov qword [gpu + VulkanTransfer.download_capacity], (65 + 4) * 4
    submit_batch 4
    expect -ENOSPC
    mov [gpu + VulkanTransfer.download_capacity], r15
    context
    mov rsi, -4
    mov edx, 2
    call vk_matvec_submit_bound_batch
    expect -EOVERFLOW

    set_case "ordem dos resultados no lote"
    mov dword [vector], __float32__(1.0)
    mov dword [vector + 4], __float32__(2.0)
    mov dword [vector + 8], __float32__(3.0)
    mov dword [vector + 12], 0x7fc00001
    submit_batch 4
    expect -ERANGE
    mov dword [vector + 12], __float32__(4.0)
    mov r14d, 4 * 65 * 4
    call set_gpu_guard
    expect 0
    submit_batch 4
    expect 0
    submit_batch 4
    expect -EBUSY
    collect 65 * 4, 0
    expect -ENOSPC
    collect r14, WAIT_NS
    expect 0
    lea rdi, [actual]
    lea rsi, [batch_expected]
    mov edx, 4
.check_batch:
    lodsd
    mov ecx, 65
    repe scasd
    jne fail
    dec edx
    jnz .check_batch
    mov rdx, [gpu + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    cmp dword [rdx + r14], GUARD
    jne fail

    set_case "troca de lote e de colunas na gravação"
    mov r14d, 65 * 4
    call set_gpu_guard
    expect 0
    submit_bound
    expect 0
    collect r14, WAIT_NS
    expect 0
    mov eax, __float32__(2.0)
    call check_bound_result
    mov rdx, [gpu + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    cmp dword [rdx + r14], GUARD
    jne fail
    lea rdi, [matrix]
    mov ecx, 65 * 2
    mov eax, __float32__(2.0)
    rep stosd
    bind_matrix 65, 2
    expect 0
    cmp dword [gpu + VulkanMatvec.recorded_positions], 0
    jne fail
    submit_bound
    expect 0
    collect r14, WAIT_NS
    expect 0
    mov eax, __float32__(6.0)
    call check_bound_result

    set_case "erro na última linha do lote sem saída parcial"
    mov dword [matrix], 0x7f7fffff
    bind_matrix 1, 1
    expect 0
    mov dword [actual], GUARD
    mov dword [actual + 4], GUARD
    submit_batch 2
    expect 0
    collect 8, WAIT_NS
    expect -ERANGE
    cmp dword [actual], GUARD
    jne fail
    cmp dword [actual + 4], GUARD
    jne fail
    lea rsi, [batch_passed]
    mov edx, batch_passed_len
    call write_stdout

    set_case "destruição de trabalho pendente"
    mov dword [matrix], __float32__(1.0)
    mov dword [vector], __float32__(1.0)
    submit 1, 1
    expect 0
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    context
    call vk_matvec_destroy
    expect 0
    lea rdi, [arena]
    call arena_destroy
    expect 0
    cmp byte [observed_timeout], 0
    je .success
    lea rsi, [timeout]
    mov edx, timeout_len
    call write_stdout
.success:
    lea rsi, [passed]
    mov edx, passed_len
    call write_stdout

    set_case "Q8_0 com bloco ímpar, pesos desalinhados e vetor após preenchimento"
    context
    mov esi, 36 + 2 * 32 * 4
    call vk_matvec_init_q8_0
    expect 0
    lea rdi, [vector]
    xor eax, eax
    mov ecx, 64
    rep stosd
    mov dword [vector], __float32__(1.0)
    mov dword [vector + 31 * 4], __float32__(1.0)
    mov dword [vector + 32 * 4], __float32__(2.0)
    submit_args 1, 32
    lea rsi, [q8_matrix]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(-63.5)
    jne fail

    set_case "validação Q8_0 e reuso em voo"
    submit_args 1, 16
    lea rsi, [q8_matrix]
    call vk_matvec_submit
    expect -EINVAL
    submit_args 1 << 62, 32
    lea rsi, [q8_matrix]
    call vk_matvec_submit
    expect -EOVERFLOW
    submit_args 1, 32
    mov rsi, -34
    call vk_matvec_submit
    expect -EOVERFLOW
    mov r15d, [gpu + VulkanMatvec.max_groups]
    mov r14d, [gpu + VulkanMatvec.max_groups_z]
    mov dword [gpu + VulkanMatvec.max_groups], 1
    mov dword [gpu + VulkanMatvec.max_groups_z], 1
    submit_args 2, 32
    lea rsi, [q8_matrix]
    call vk_matvec_submit
    expect -ENOSPC
    mov [gpu + VulkanMatvec.max_groups], r15d
    mov [gpu + VulkanMatvec.max_groups_z], r14d
    context
    lea rsi, [q8_matrix]
    mov edx, 1
    mov ecx, 32
    call vk_matvec_bind_matrix
    expect 0
    mov rdx, [gpu + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    cmp word [rdx + 34], 0
    jne fail
    submit_batch 3
    expect -ENOSPC
    mov dword [vector + 32 * 4], __float32__(33554432.0)
    submit_batch 2
    expect -ERANGE
    collect 8, 0
    expect -ENOENT
    mov dword [vector + 32 * 4], __float32__(2.0)
    submit_batch 2
    expect 0
    submit_batch 1
    expect -EBUSY
    collect 8, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(-63.5)
    jne fail
    cmp dword [actual + 4], __float32__(1.0)
    jne fail

    set_case "rejeição de escala Q8_0 inválida e invalidação do vínculo"
    mov word [q8_matrix], 0x7e00
    context
    lea rsi, [q8_matrix]
    mov edx, 1
    mov ecx, 32
    call vk_matvec_bind_matrix
    expect -ERANGE
    submit_batch 2
    expect -ENOENT
    mov word [q8_matrix], 0x8001
    submit_args 1, 32
    lea rsi, [q8_matrix]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(0.000007569789886474609375)
    jne fail
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [q8_passed]
    mov edx, q8_passed_len
    call write_stdout

    set_case "faixa de descritor grande e limites do eixo Z"
    context
    mov rsi, 0x100000004
    mov edx, WIDE_BYTES + 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_Q8_0
    call vk_matvec_init_sized_on_device
    expect -ENOSPC
    call check_released
    context
    mov esi, VKT_MAX_CAPACITY + 4
    mov edx, WIDE_BYTES + 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_Q8_0
    call vk_matvec_init_sized_on_device
    expect 0
    cmp qword [gpu + VulkanTransfer.download_capacity], WIDE_BYTES + 4
    jne fail
    cmp dword [gpu + VulkanMatvec.max_groups], 65535
    jb fail
    mov dword [gpu + VulkanMatvec.max_groups], 65535
    mov r15d, [gpu + VulkanMatvec.max_groups_z]
    mov dword [gpu + VulkanMatvec.max_groups_z], 2
    context
    lea rsi, [wide_matrix]
    mov edx, WIDE_ROWS
    mov ecx, 32
    call vk_matvec_bind_matrix
    expect -ENOSPC
    mov [gpu + VulkanMatvec.max_groups_z], r15d

    set_case "projeção Q8_0 larga e cauda do despacho"
    lea rdi, [wide_matrix]
    xor ecx, ecx
.make_wide:
    mov eax, ecx
    and eax, 127
    mov word [rdi], 0x3800
    mov [rdi + 2], al
    add rdi, GGUF_Q8_0_BLOCK_BYTES
    inc ecx
    cmp ecx, WIDE_ROWS
    jb .make_wide
    context
    lea rsi, [wide_matrix]
    mov edx, WIDE_ROWS
    mov ecx, 32
    call vk_matvec_bind_matrix
    expect 0
    mov r14d, WIDE_BYTES
    call set_gpu_guard
    expect 0
    lea rdi, [vector]
    mov ecx, 32
    xor eax, eax
    rep stosd
    mov dword [vector], __float32__(2.0)
    submit_bound
    expect 0
    context
    lea rsi, [wide_actual]
    mov edx, WIDE_BYTES
    mov rcx, WAIT_NS
    call vk_matvec_collect
    expect 0
    mov rdx, [gpu + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    cmp dword [rdx + WIDE_BYTES], GUARD
    jne fail
    lea rsi, [wide_actual]
    xor ecx, ecx
.check_wide:
    mov eax, ecx
    and eax, 127
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    cmp eax, [rsi + rcx * 4]
    jne fail
    inc ecx
    cmp ecx, WIDE_ROWS
    jb .check_wide
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [wide_passed]
    mov edx, wide_passed_len
    call write_stdout

    set_case "Q4_0 com escalas distintas, dois nibbles e duas ativações"
    context
    mov esi, ((3 * GGUF_Q4_0_BLOCK_BYTES + 3) & -4) + 2 * GGUF_Q8_0_BLOCK_ELEMENTS * 4
    mov edx, 3 * 2 * 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_Q4_0
    call vk_matvec_init_sized_on_device
    expect 0
    context
    lea rsi, [q4_0_matrix]
    mov edx, 3
    mov ecx, GGUF_Q8_0_BLOCK_ELEMENTS - 1
    call vk_matvec_bind_matrix
    expect -EINVAL
    context
    lea rsi, [q4_0_matrix]
    mov edx, 3
    mov ecx, GGUF_Q8_0_BLOCK_ELEMENTS
    call vk_matvec_bind_matrix
    expect 0
    lea rdi, [vector]
    mov ecx, 2 * GGUF_Q8_0_BLOCK_ELEMENTS
    xor eax, eax
    rep stosd
    mov dword [vector], __float32__(1.0)
    mov dword [vector + 16 * 4], __float32__(2.0)
    mov dword [vector + 32 * 4], __float32__(-2.0)
    mov dword [vector + 48 * 4], __float32__(1.0)
    submit_batch 3
    expect -ENOSPC
    submit_batch 2
    expect 0
    submit_bound
    expect -EBUSY
    collect 3 * 2 * 4, WAIT_NS
    expect 0
    lea rsi, [q4_0_expected]
    lea rdi, [actual]
    mov ecx, 6
    repe cmpsd
    jne fail

    set_case "Q4_0 com escala infinita no segundo bloco"
    mov word [q4_0_matrix + GGUF_Q4_0_BLOCK_BYTES], 0xfc00
    context
    lea rsi, [q4_0_matrix]
    mov edx, 3
    mov ecx, GGUF_Q8_0_BLOCK_ELEMENTS
    call vk_matvec_bind_matrix
    expect -ERANGE
    submit_bound
    expect -ENOENT
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [q4_0_passed]
    mov edx, q4_0_passed_len
    call write_stdout

    set_case "F16 em matrizes ímpares, subnormal e infinito"
    check_half_projection GGUF_TENSOR_F16, f16_matrix, 0x7c00
    set_case "F16 multiplicado por ativação FP32 subnormal"
    context
    mov esi, 8
    mov edx, 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_F16
    call vk_matvec_init_sized_on_device
    expect 0
    mov dword [vector], 0x00400000
    submit_args 1, 1
    lea rsi, [f16_matrix + 2]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], 0x00800000
    jne fail
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    set_case "BF16 em matrizes ímpares e NaN"
    check_half_projection GGUF_TENSOR_BF16, bf16_matrix, 0x7fc0
    set_case "BF16 com expoente alto e finito"
    context
    mov esi, 8
    mov edx, 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_BF16
    call vk_matvec_init_sized_on_device
    expect 0
    mov dword [vector], __float32__(0.5)
    submit_args 1, 1
    lea rsi, [bf16_large]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], 0x7b800000
    jne fail
    set_case "BF16 multiplicado por ativação FP32 subnormal"
    mov dword [vector], 1
    submit_args 1, 1
    lea rsi, [bf16_large]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], 0x31800000
    jne fail
    set_case "BF16 subnormal multiplicado por 2^126"
    mov dword [vector], 0x7e800000
    submit_args 1, 1
    lea rsi, [bf16_subnormal]
    call vk_matvec_submit
    expect 0
    collect 4, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(0.0078125)
    jne fail
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [half_passed]
    mov edx, half_passed_len
    call write_stdout

    set_case "BF16 com transposição em bloco, caudas e duas matrizes"
    context
    mov esi, 2 * BF16_TILE_WEIGHTS * 2 + 2 * BF16_TILE_COLS * 4
    mov edx, 2 * BF16_TILE_ROWS * 2 * 4
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_BF16
    call vk_matvec_init_sized_on_device
    expect 0
    xor ecx, ecx
    xor r8d, r8d
.fill_bf16_row:
    xor r9d, r9d
.fill_bf16_col:
    ; A[r,c] = r + 2c + 1, B[r,c] = -A[r,c].
    lea eax, [r8 + r9 * 2 + 1]
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    shr eax, 16
    mov [bf16_tile + rcx * 2], ax
    or eax, 0x8000
    mov [bf16_tile + BF16_TILE_WEIGHTS * 2 + rcx * 2], ax
    inc ecx
    inc r9d
    cmp r9d, BF16_TILE_COLS
    jb .fill_bf16_col
    inc r8d
    cmp r8d, BF16_TILE_ROWS
    jb .fill_bf16_row
    lea rsi, [bf16_tile_vectors]
    lea rdi, [vector]
    mov ecx, 2 * BF16_TILE_COLS
    rep movsd
    bind_bf16_tile_pair
    expect 0
    submit_batch 2
    expect 0
    collect 2 * BF16_TILE_ROWS * 2 * 4, WAIT_NS
    expect 0
    lea rdi, [actual]
    xor ecx, ecx
.check_bf16_tile:
    lea eax, [rcx + 4 * BF16_TILE_COLS - 3]
    neg eax
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    cmp [rdi + rcx * 4], eax
    jne fail
    xor eax, 0x80000000
    cmp [rdi + (BF16_TILE_ROWS + rcx) * 4], eax
    jne fail
    lea eax, [rcx + BF16_TILE_COLS]
    imul eax, BF16_TILE_COLS
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    cmp [rdi + (2 * BF16_TILE_ROWS + rcx) * 4], eax
    jne fail
    xor eax, 0x80000000
    cmp [rdi + (3 * BF16_TILE_ROWS + rcx) * 4], eax
    jne fail
    inc ecx
    cmp ecx, BF16_TILE_ROWS
    jb .check_bf16_tile

    set_case "BF16 com NaN no bloco 4 x 4"
    mov word [bf16_tile], 0x7fc0
    bind_bf16_tile_pair
    expect -ERANGE
    submit_bound
    expect -ENOENT
    mov word [bf16_tile], 0x3f80
    set_case "BF16 com infinito na cauda de colunas da segunda matriz"
    mov word [bf16_tile + (BF16_TILE_WEIGHTS + BF16_TILE_COLS - 1) * 2], 0xff80
    bind_bf16_tile_pair
    expect -ERANGE
    submit_bound
    expect -ENOENT
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [bf16_tile_passed]
    mov edx, bf16_tile_passed_len
    call write_stdout

    set_case "submissão Q4_K e escala dmin"
    lea rdi, [vector]
    mov ecx, 2 * GGUF_K_BLOCK_ELEMENTS
    xor eax, eax
    rep stosd
    mov dword [vector], __float32__(1.0)
    mov dword [vector + GGUF_K_BLOCK_ELEMENTS * 4], __float32__(-2.0)
    check_k_projection GGUF_TENSOR_Q4_K, GGUF_Q4_K_BLOCK_BYTES, q4_k_matrix, 2, __float32__(5.75), __float32__(-11.5)

    set_case "submissão Q5_K com o quinto bit e origem desalinhada"
    mov dword [vector + (GGUF_K_BLOCK_ELEMENTS - 1) * 4], __float32__(1.0)
    mov dword [vector + (2 * GGUF_K_BLOCK_ELEMENTS - 1) * 4], __float32__(0.5)
    check_k_projection GGUF_TENSOR_Q5_K, GGUF_Q5_K_BLOCK_BYTES, q5_k_matrix, 2, __float32__(90.25), __float32__(0.75)
    mov dword [vector + (GGUF_K_BLOCK_ELEMENTS - 1) * 4], 0
    mov dword [vector + (2 * GGUF_K_BLOCK_ELEMENTS - 1) * 4], 0

    set_case "submissão Q6_K e preenchimento"
    check_k_projection GGUF_TENSOR_Q6_K, GGUF_Q6_K_BLOCK_BYTES, q6_k_matrix, GGUF_Q6_K_BLOCK_BYTES - 2, \
        __float32__(0.000002324581146240234375), __float32__(-0.00000464916229248046875)
    lea rsi, [k_passed]
    mov edx, k_passed_len
    call write_stdout

    set_case "vínculo de duas matrizes e limites cumulativos"
    context
    mov esi, 2 * GGUF_Q8_0_BLOCK_BYTES + GGUF_Q8_0_BLOCK_ELEMENTS * 4
    mov edx, 8
    xor ecx, ecx
    mov r8d, GGUF_TENSOR_Q8_0
    call vk_matvec_init_sized_on_device
    expect 0
    bind_q8_pair_args 1
    xor edx, edx
    call vk_matvec_bind_matrix_pair
    expect -EINVAL
    bind_q8_pair_args 1 << 63
    call vk_matvec_bind_matrix_pair
    expect -EOVERFLOW
    bind_q8_pair_args 1
    mov rdx, -GGUF_Q8_0_BLOCK_BYTES
    call vk_matvec_bind_matrix_pair
    expect -EOVERFLOW
    bind_q8_pair_args 2
    call vk_matvec_bind_matrix_pair
    expect -ENOSPC

    set_case "ordem do par e preservação da faixa em voo"
    mov word [q8_matrix], 0x3800
    mov dword [vector + 31 * 4], __float32__(1.0)
    bind_q8_pair_args 1
    call vk_matvec_bind_matrix_pair
    expect 0
    submit_bound
    expect 0
    bind_q8_pair_args 1
    call vk_matvec_bind_matrix_pair
    expect -EBUSY
    collect 8, WAIT_NS
    expect 0
    cmp dword [actual], __float32__(-63.5)
    jne fail
    cmp dword [actual + 4], __float32__(3.0)
    jne fail

    set_case "escala inválida na segunda matriz"
    mov word [q8_second_matrix], 0x7e00
    bind_q8_pair_args 1
    call vk_matvec_bind_matrix_pair
    expect -ERANGE
    submit_bound
    expect -ENOENT
    context
    call vk_matvec_destroy
    expect 0
    call check_released
    lea rsi, [pair_passed]
    mov edx, pair_passed_len
    call write_stdout
    jmp exit_ok

.allocation_failure:
    set_case "falha de alocação injetada"
    context
    mov esi, CAPACITY
    call vk_matvec_init
    expect VK_ERROR_OUT_OF_DEVICE_MEMORY
    call check_released
    lea rsi, [failure_passed]
    mov edx, failure_passed_len
    call write_stdout
    jmp exit_ok

; rdi = destino, ecx = quantidade, edx = semente. Gera valores FP32 finitos.
fill_values:
    imul edx, edx, 1664525
    add edx, 1013904223
    mov eax, edx
    shr eax, 24
    sub eax, 128
    cvtsi2ss xmm0, eax
    mulss xmm0, [scale]
    movss [rdi], xmm0
    add rdi, 4
    dec ecx
    jnz fill_values
    ret

; Marca a primeira posição após a saída diretamente no mapa privado.
; r14 = bytes de resultado. O contexto está ocioso.
set_gpu_guard:
    sub rsp, VkMappedMemoryRange_size
    lea rdx, [gpu]
    mov rax, [rdx + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    mov dword [rax + r14], GUARD
    vkt_init_info rsp, VkMappedMemoryRange, VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
    mov rax, [rdx + VulkanTransfer.download + VulkanTransferBuffer.memory]
    mov [rsp + VkMappedMemoryRange.memory], rax
    mov qword [rsp + VkMappedMemoryRange.size], VK_WHOLE_SIZE
    mov rdi, [rdx + VulkanTransfer.device]
    mov esi, 1
    mov rdx, rsp
    call vkFlushMappedMemoryRanges wrt ..plt
    cdqe
    add rsp, VkMappedMemoryRange_size
    ret

; rsi = primeira posição protegida. Confere até o final da saída.
check_guard:
    lea rdx, [actual + (MAX_ROWS + 1) * 4]
.next:
    cmp dword [rsi], GUARD
    jne fail
    add rsi, 4
    cmp rsi, rdx
    jb .next
    ret

check_released:
    lea rdi, [gpu]
    mov ecx, VulkanMatvec_size / 8
    xor eax, eax
    repe scasq
    jne fail
    ret

; eax = valor esperado nas 65 linhas de uma matriz retida.
check_bound_result:
    lea rdi, [actual]
    mov ecx, 65
    repe scasd
    jne fail
    ret

write_stdout:
    mov eax, SYS_write
    mov edi, 1
    syscall
    ret
exit_ok:
    mov eax, SYS_exit
    xor edi, edi
    syscall
fail:
    mov rsi, rbx
    mov edx, ebp
    mov eax, SYS_write
    mov edi, 2
    syscall
    mov eax, SYS_exit_group ; encerra também as threads do driver em caso de falha
    mov edi, 1
    syscall
