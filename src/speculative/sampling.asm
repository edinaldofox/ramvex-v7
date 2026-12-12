bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern exp_nonpositive
global sampling_uniform:function, softmax_weights_f32:function
global categorical_sample_f64:function, speculative_sample_f64:function

struc SampleFrame
 .accept_uniform: resq 1
 .draw_uniform: resq 1
 .target_sum: resq 1
 .draft_sum: resq 1
 .mxcsr: resd 1
 .pad: resd 1
 .align: resq 1
 .residual: resq STORIES_VOCABULARY
endstruc

section .rodata
align 8
one: dq 1.0
unit53: dq 0.00000000000000011102230246251565404236316680908203125
mxcsr_default: dd 0x1f80

section .text

; rdi = estado uint64_t exclusivo. SplitMix64 devolve um uniforme em [0,1).
sampling_uniform:
    mov rax, 0x9e3779b97f4a7c15
    add rax, [rdi]
    mov [rdi], rax
    mov rcx, rax
    shr rcx, 30
    xor rax, rcx
    mov rdx, 0xbf58476d1ce4e5b9
    imul rax, rdx
    mov rcx, rax
    shr rcx, 27
    xor rax, rcx
    mov rdx, 0x94d049bb133111eb
    imul rax, rdx
    mov rcx, rax
    shr rcx, 31
    xor rax, rcx
    shr rax, 11
    cvtsi2sd xmm0, rax
    mulsd xmm0, [unit53]
    ret

; rdi = logits FP32, rsi = quantidade, rdx = pesos FP64.
; Escreve exp(logit - máximo) para softmax com temperatura 1.
softmax_weights_f32:
    test rdi, rdi
    jz .invalid
    test rdx, rdx
    jz .invalid
    test dil, 3
    jnz .invalid
    test dl, 7
    jnz .invalid
    test rsi, rsi
    jz .invalid
    cmp rsi, STORIES_VOCABULARY
    ja .invalid
    lea rax, [rdi + rsi * 4]
    cmp rax, rdi
    jb .overflow
    lea rcx, [rdx + rsi * 8]
    cmp rcx, rdx
    jb .overflow
    cmp rdx, rax
    jae .setup
    cmp rcx, rdi
    ja .invalid
.setup:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
    stmxcsr [rsp]
    ldmxcsr [mxcsr_default]
    movss xmm4, [rbx]
.max:
    mov eax, [rbx + r14 * 4]
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    maxss xmm4, [rbx + r14 * 4]
    inc r14
    cmp r14, r12
    jb .max
    cvtss2sd xmm4, xmm4
    xor r14d, r14d
.exp:
    cvtss2sd xmm0, [rbx + r14 * 4]
    subsd xmm0, xmm4
    call exp_nonpositive
    movsd [r13 + r14 * 8], xmm0
    inc r14
    cmp r14, r12
    jb .exp
    xor eax, eax
    jmp .restore
.nonfinite:
    mov rax, -ERANGE
.restore:
    ldmxcsr [rsp]
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = pesos FP64 em [0,1], rsi = quantidade, xmm0 = uniforme em [0,1).
; Retorna o ID categórico ou -errno. Normaliza pela massa total.
categorical_sample_f64:
    push rbx
    push r12
    sub rsp, 24
    mov rbx, rdi
    mov r12, rsi
    movsd [rsp], xmm0
    stmxcsr [rsp + 8]
    ldmxcsr [mxcsr_default]
    call check_uniform
    test rax, rax
    jnz .restore
    call weight_sum
    test rax, rax
    jnz .restore
    movapd xmm1, xmm0
    mulsd xmm1, [rsp]
    mov rdi, rbx
    mov rsi, r12
    call choose_weight
.restore:
    ldmxcsr [rsp + 8]
    add rsp, 24
    pop r12
    pop rbx
    ret

; rdi = pesos p, rsi = pesos q, rdx = quantidade, rcx = candidato,
; r8 = SampleDecision. xmm0/xmm1 = uniformes de aceitação e correção.
; Retorna 0 ou -errno. Normaliza p e q e preserva a saída em erros.
speculative_sample_f64:
    test r8, r8
    jz .invalid
    test r8b, 7
    jnz .invalid
    cmp rcx, rdx
    jae .invalid
    lea rax, [r8 + SampleDecision_size]
    cmp rax, r8
    jb .overflow
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, SampleFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    movsd [rsp + SampleFrame.accept_uniform], xmm0
    movsd [rsp + SampleFrame.draw_uniform], xmm1
    stmxcsr [rsp + SampleFrame.mxcsr]
    ldmxcsr [mxcsr_default]
    call check_uniform
    test rax, rax
    jnz .restore
    movsd xmm0, [rsp + SampleFrame.draw_uniform]
    call check_uniform
    test rax, rax
    jnz .restore
    mov rdi, rbx
    mov rsi, r13
    call weight_sum
    test rax, rax
    jnz .restore
    movsd [rsp + SampleFrame.target_sum], xmm0
    mov rdi, r12
    mov rsi, r13
    call weight_sum
    test rax, rax
    jnz .restore
    movsd [rsp + SampleFrame.draft_sum], xmm0

    movsd xmm2, [rbx + r14 * 8]
    divsd xmm2, [rsp + SampleFrame.target_sum]
    movsd xmm3, [r12 + r14 * 8]
    divsd xmm3, xmm0
    xorpd xmm4, xmm4
    ucomisd xmm3, xmm4
    jbe .zero_draft
    ucomisd xmm2, xmm3
    jae .accepted
    divsd xmm2, xmm3
    ucomisd xmm2, [rsp + SampleFrame.accept_uniform]
    ja .accepted

    ; Cada componente da correção é max(0, p normalizado - q normalizado).
    xorpd xmm0, xmm0
    xor ecx, ecx
.residual:
    movsd xmm2, [rbx + rcx * 8]
    divsd xmm2, [rsp + SampleFrame.target_sum]
    movsd xmm3, [r12 + rcx * 8]
    divsd xmm3, [rsp + SampleFrame.draft_sum]
    subsd xmm2, xmm3
    maxsd xmm2, xmm4
    movsd [rsp + SampleFrame.residual + rcx * 8], xmm2
    addsd xmm0, xmm2
    inc rcx
    cmp rcx, r13
    jb .residual
    ucomisd xmm0, xmm4
    jbe .empty_residual
    movapd xmm1, xmm0
    mulsd xmm1, [rsp + SampleFrame.draw_uniform]
    lea rdi, [rsp + SampleFrame.residual]
    mov rsi, r13
    call choose_weight
    mov [r15 + SampleDecision.token], rax
    mov qword [r15 + SampleDecision.accepted], 0
    xor eax, eax
    jmp .restore
.accepted:
    mov [r15 + SampleDecision.token], r14
    mov qword [r15 + SampleDecision.accepted], 1
    xor eax, eax
    jmp .restore
.zero_draft:
    mov rax, -EINVAL
    jmp .restore
.empty_residual:
    mov rax, -ERANGE
.restore:
    ldmxcsr [rsp + SampleFrame.mxcsr]
    add rsp, SampleFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; xmm0 = uniforme. Preserva os registradores de argumentos inteiros.
check_uniform:
    xorpd xmm2, xmm2
    ucomisd xmm0, xmm2
    jb .invalid
    ucomisd xmm0, [one]
    jae .invalid
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = pesos FP64, rsi = quantidade. xmm0 = massa positiva, rax = status.
weight_sum:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rsi, rsi
    jz .invalid
    cmp rsi, STORIES_VOCABULARY
    ja .invalid
    lea rax, [rdi + rsi * 8]
    cmp rax, rdi
    jb .overflow
    xor ecx, ecx
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
.weight:
    movsd xmm2, [rdi + rcx * 8]
    ucomisd xmm2, xmm1
    jb .invalid
    ucomisd xmm2, [one]
    ja .invalid
    addsd xmm0, xmm2
    inc rcx
    cmp rcx, rsi
    jb .weight
    ucomisd xmm0, xmm1
    jbe .invalid
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = pesos validados, rsi = quantidade, xmm1 = limiar em massa.
; Em arredondamento no limite superior, escolhe o último peso positivo.
choose_weight:
    xor ecx, ecx
    xor eax, eax
    xorpd xmm0, xmm0
    xorpd xmm3, xmm3
.weight:
    movsd xmm2, [rdi + rcx * 8]
    ucomisd xmm2, xmm3
    jbe .next
    mov rax, rcx
    addsd xmm0, xmm2
    ucomisd xmm0, xmm1
    ja .done
.next:
    inc rcx
    cmp rcx, rsi
    jb .weight
.done:
    ret
