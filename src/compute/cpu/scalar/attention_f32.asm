bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_checkpoint, arena_alloc, arena_rollback, kv_cache_get, kv_cache_get_draft
global attention_f32_scalar:function, attention_f32_scalar_draft:function
global attention_f32_scalar_slice_draft:function, exp_nonpositive:function

struc AttentionScore
 .score: resq 1
 .value: resq 1
endstruc

struc AttentionAccumulator
 .sum: resq 1
 .correction: resq 1
endstruc

struc AttentionFrame
 .entry: resb KvEntry_size
 .cache: resq 1
 .workspace_bytes: resq 1
 .scores: resq 1
 .accumulator: resq 1
 .scale: resq 1
 .maximum: resq 1
 .mxcsr: resd 1
 .include_draft: resd 1
 .failure: resq 1
 .head_offset: resq 1
 .pad: resq 1
endstruc

; TwoSum conserva o erro do arredondamento na soma compensada.
; Argumentos em XMM: soma, termo (consumido), correção. Usa xmm8–xmm10.
%macro compensated_add 3
    movapd xmm8, %1
    addsd %1, %2
    movapd xmm9, %1
    subsd xmm9, xmm8
    movapd xmm10, %1
    subsd xmm10, xmm9
    subsd xmm8, xmm10
    subsd %2, xmm9
    addsd %2, xmm8
    addsd %3, %2
%endmacro

section .rodata
align 8
negative_infinity: dq 0xfff0000000000000
exp_minimum: dq -708.0
log2_e: dq 1.4426950408889634
log_2: dq 0.6931471805599453
; Coeficientes de 1/n! para o polinômio de exp no intervalo reduzido.
exp_coefficients:
    dq 1.0, 1.0, 0.5, 0.16666666666666666
    dq 0.041666666666666664, 0.008333333333333333, 0.001388888888888889
    dq 0.0001984126984126984, 0.0000248015873015873, 0.0000027557319223985893
    dq 0.0000002755731922398589, 0.00000002505210838544172, 0.00000000208767569878681
mxcsr_default: dd 0x1f80

section .text

; SysV AMD64: rdi = KvCache, rsi = arena de trabalho, rdx = Q, rcx = Y,
; r8 = posição confirmada inclusiva, r9 = largura em elementos FP32.
; rax = 0 ou -errno. Preserva os registradores não voláteis e o MXCSR.
; Exige posse exclusiva da arena de trabalho, com cache estável para leitura.
; Q e Y são regiões válidas, separadas dos descritores e do temporário.
; A saída é publicada depois de validar os resultados de toda a cabeça.
attention_f32_scalar:
    xor r10d, r10d
    jmp attention_impl

; Mesma ABI. Consulta também pares provisórios com posse exclusiva do cache.
attention_f32_scalar_draft:
    mov r10d, 1
    jmp attention_impl

; Mesma ABI incluindo pares provisórios. O sétimo argumento é o
; deslocamento em bytes de uma cabeça dentro de cada vetor K e V.
attention_f32_scalar_slice_draft:
    mov r10d, 3
attention_impl:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    lea rax, [rdi + KvCache.arena]
    cmp rsi, rax
    je .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    test rcx, rcx
    jz .invalid
    mov rax, rdx
    or rax, rcx
    test al, 3
    jnz .invalid
    test r9, r9
    jz .invalid
    mov rax, r9
    shr rax, 62
    jnz .overflow
    lea r11, [r9 * 4]
    test r10b, 2
    jnz .check_slice
    cmp r11, [rdi + KvCache.vector_bytes]
    jne .invalid
    jmp .check_vectors
.check_slice:
    mov rax, [rsp + 8]
    test al, 3
    jnz .invalid
    add rax, r11
    jc .overflow
    cmp rax, [rdi + KvCache.vector_bytes]
    ja .invalid
.check_vectors:
    lea rax, [rdx + r11]
    cmp rax, rdx
    jb .overflow
    lea rax, [rcx + r11]
    cmp rax, rcx
    jb .overflow

    ; A saída deve ficar fora da arena que contém o prefixo confirmado.
    mov r11, [rdi + KvCache.arena + Arena.capacity]
    add r11, [rdi + KvCache.arena + Arena.base]
    cmp rcx, r11
    jae .check_position
    cmp rax, [rdi + KvCache.arena + Arena.base]
    ja .invalid
.check_position:
    mov rax, [rdi + KvCache.token_count]
    test r10d, r10d
    jz .check_limit
    add rax, [rdi + KvCache.pending_count]
.check_limit:
    cmp r8, rax
    jae .missing
    inc r8

    ; Cada posição e cada componente acumulado usam 16 bytes.
    mov r11, r8
    add r11, r9
    jc .overflow
    mov rax, r11
    shr rax, 60
    jnz .overflow
    shl r11, 4

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, AttentionFrame_size
    mov rbx, rsi
    mov r12, rdx
    mov r13, rcx
    mov r14, r8
    mov r15, r9
    mov [rsp + AttentionFrame.cache], rdi
    mov [rsp + AttentionFrame.workspace_bytes], r11
    mov [rsp + AttentionFrame.include_draft], r10d
    xor eax, eax
    test r10b, 2
    jz .store_offset
    mov rax, [rsp + AttentionFrame_size + 7 * 8]
.store_offset:
    mov [rsp + AttentionFrame.head_offset], rax

    mov rdi, rbx
    call arena_checkpoint
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov rsi, [rsp + AttentionFrame.workspace_bytes]
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release_error
    mov [rsp + AttentionFrame.scores], rax
    mov rcx, r14
    shl rcx, 4
    add rax, rcx
    mov [rsp + AttentionFrame.accumulator], rax
    mov rdi, rax
    mov rcx, r15
    add rcx, rcx
    xor eax, eax
    rep stosq

    stmxcsr [rsp + AttentionFrame.mxcsr]
    ldmxcsr [mxcsr_default]
    cvtsi2sd xmm0, r15
    sqrtsd xmm0, xmm0
    movsd [rsp + AttentionFrame.scale], xmm0
    mov rax, [negative_infinity]
    mov [rsp + AttentionFrame.maximum], rax

    xor ebp, ebp
.score:
    mov rdi, [rsp + AttentionFrame.cache]
    mov rsi, rbp
    lea rdx, [rsp + AttentionFrame.entry]
    cmp dword [rsp + AttentionFrame.include_draft], 0
    jne .get_draft
    call kv_cache_get
    jmp .check_entry
.get_draft:
    call kv_cache_get_draft
.check_entry:
    test rax, rax
    jnz .restore_fpu_error
    mov rsi, [rsp + AttentionFrame.entry + KvEntry.key]
    add rsi, [rsp + AttentionFrame.head_offset]
    xor ecx, ecx
    xorpd xmm0, xmm0
    xorpd xmm3, xmm3
.dot:
    cvtss2sd xmm1, [r12 + rcx * 4]
    cvtss2sd xmm2, [rsi + rcx * 4]
    mulsd xmm1, xmm2
    compensated_add xmm0, xmm1, xmm3
    inc rcx
    cmp rcx, r15
    jb .dot
    addsd xmm0, xmm3
    divsd xmm0, [rsp + AttentionFrame.scale]
    movq rax, xmm0
    shl rax, 1
    shr rax, 53
    cmp eax, 0x7ff
    je .nonfinite

    mov r9, rbp
    shl r9, 4
    add r9, [rsp + AttentionFrame.scores]
    movsd [r9 + AttentionScore.score], xmm0
    mov rax, [rsp + AttentionFrame.entry + KvEntry.value]
    add rax, [rsp + AttentionFrame.head_offset]
    mov [r9 + AttentionScore.value], rax
    maxsd xmm0, [rsp + AttentionFrame.maximum]
    movsd [rsp + AttentionFrame.maximum], xmm0
    inc rbp
    cmp rbp, r14
    jb .score

    xorpd xmm4, xmm4
    xorpd xmm5, xmm5
    mov r9, [rsp + AttentionFrame.scores]
    mov rdi, [rsp + AttentionFrame.accumulator]
    xor ebp, ebp
.weight:
    movsd xmm0, [r9 + AttentionScore.score]
    subsd xmm0, [rsp + AttentionFrame.maximum]
    call exp_nonpositive
    movapd xmm1, xmm0
    compensated_add xmm4, xmm1, xmm5

    mov rsi, [r9 + AttentionScore.value]
    mov r8, rdi
    xor ecx, ecx
.accumulate:
    cvtss2sd xmm1, [rsi + rcx * 4]
    mulsd xmm1, xmm0
    movsd xmm2, [r8 + AttentionAccumulator.sum]
    movsd xmm3, [r8 + AttentionAccumulator.correction]
    compensated_add xmm2, xmm1, xmm3
    movsd [r8 + AttentionAccumulator.sum], xmm2
    movsd [r8 + AttentionAccumulator.correction], xmm3
    add r8, AttentionAccumulator_size
    inc rcx
    cmp rcx, r15
    jb .accumulate
    add r9, AttentionScore_size
    inc rbp
    cmp rbp, r14
    jb .weight

    ; Compacta para FP32 à medida que os acumuladores FP64 são consumidos.
    ; O denominador inclui exp(0) e é positivo.
    addsd xmm4, xmm5
    mov r8, rdi
    xor ecx, ecx
.normalize:
    movsd xmm0, [r8 + AttentionAccumulator.sum]
    addsd xmm0, [r8 + AttentionAccumulator.correction]
    divsd xmm0, xmm4
    cvtsd2ss xmm0, xmm0
    movd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [rdi + rcx * 4], xmm0
    add r8, AttentionAccumulator_size
    inc rcx
    cmp rcx, r15
    jb .normalize

    ldmxcsr [rsp + AttentionFrame.mxcsr]
    mov rsi, rdi
    mov rdi, r13
    mov rcx, r15
    rep movsd
    mov rdi, rbx
    call arena_rollback
    jmp .return

.nonfinite:
    mov rax, -ERANGE
.restore_fpu_error:
    ldmxcsr [rsp + AttentionFrame.mxcsr]
.release_error:
    mov [rsp + AttentionFrame.failure], rax
    mov rdi, rbx
    call arena_rollback
    test rax, rax
    cmovz rax, [rsp + AttentionFrame.failure]
.return:
    add rsp, AttentionFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.missing:
    mov rax, -ENOENT
    ret

; xmm0 recebe um FP64 finito <= 0 e devolve exp(x). Usa o MXCSR do kernel.
; Reduz para x = k*ln(2) + r com |r| <= ln(2)/2 e aplica Horner em r.
; Altera somente rax, rcx, rdx, xmm0–xmm2 e flags.
exp_nonpositive:
    ucomisd xmm0, [exp_minimum]
    jb .zero
    movapd xmm1, xmm0
    mulsd xmm1, [log2_e]
    cvtsd2si eax, xmm1
    cvtsi2sd xmm1, eax
    mulsd xmm1, [log_2]
    subsd xmm0, xmm1
    add eax, 1023
    shl rax, 52
    movq xmm2, rax

    lea rdx, [exp_coefficients]
    movsd xmm1, [rdx + 12 * 8]
    mov ecx, 11
.polynomial:
    mulsd xmm1, xmm0
    addsd xmm1, [rdx + rcx * 8]
    dec ecx
    jns .polynomial
    mulsd xmm1, xmm2
    movapd xmm0, xmm1
    ret
.zero:
    xorpd xmm0, xmm0
    ret
