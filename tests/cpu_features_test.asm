bits 64
default rel

%include "cpu_features.inc"
%include "linux.inc"

extern cpu_detect_features, cpu_detect_features_mock
global _start, cpu_test_cpuid:function, cpu_test_xgetbv:function

CPUID_READY equ 0x1c000000
CPUID_READY_FMA equ 0x1c001000
PRESERVED_RBX equ 0x92b1379ce54f281d

struc FeatureCase
 .max_leaf: resd 1
 .leaf1_ecx: resd 1
 .leaf7_ebx: resd 1
 .xcr0_low: resd 1
 .xcr0_high: resd 1
 .features: resd 1
 .probes: resd 1
endstruc

section .rodata
align 4
cases:
; Folha máxima, ECX(1), EBX(7,0), XCR0 baixo/alto, máscara e total de sondas.
    dd 0, CPUID_READY_FMA, 32, 7, 0, 0, 1
    dd 7, 0, 32, 7, 0, 0, 2
    dd 7, 0x18001000, 32, 7, 0, 0, 2 ; XSAVE ausente.
    dd 7, 0x14001000, 32, 7, 0, 0, 2 ; OSXSAVE ausente.
    dd 7, 0x0c001000, 32, 7, 0, 0, 2 ; AVX ausente.
    dd 7, CPUID_READY_FMA, 32, 1, 0, 0, 3 ; Apenas x87.
    dd 7, CPUID_READY_FMA, 32, 3, 0, 0, 3 ; XMM sem YMM.
    dd 7, CPUID_READY_FMA, 32, 5, 0, 0, 3 ; YMM sem XMM.
    dd 7, CPUID_READY_FMA, 32, 1, 6, 0, 3 ; Bits altos de XCR0 são independentes.
    dd 1, CPUID_READY_FMA, 32, 7, 0, CPU_FEATURE_AVX | CPU_FEATURE_FMA, 3
    dd 6, CPUID_READY, 32, 7, 0, CPU_FEATURE_AVX, 3
    dd 7, CPUID_READY, 32, 7, 0, CPU_FEATURE_AVX | CPU_FEATURE_AVX2, 4
    dd 7, CPUID_READY_FMA, 0, 7, 0, CPU_FEATURE_AVX | CPU_FEATURE_FMA, 4
    dd 7, CPUID_READY, 16, 7, 0, CPU_FEATURE_AVX, 4 ; Bit vizinho de AVX2.
    dd 7, CPUID_READY_FMA, 32, 7, 0, CPU_FEATURE_AVX | CPU_FEATURE_AVX2 | CPU_FEATURE_FMA, 4
    dd 13, CPUID_READY_FMA, 32, 0xe7, 1, CPU_FEATURE_AVX | CPU_FEATURE_AVX2 | CPU_FEATURE_FMA, 4
cases_end:
passed: db "RAMVEX: detecção nativa e 16 cenários de CPUID/XGETBV conferidos", 10
passed_len equ $ - passed
failed: db "RAMVEX: falha no teste de detecção da CPU", 10
failed_len equ $ - failed

section .bss
probes: resd 1

section .text
_start:
    mov rbx, PRESERVED_RBX
    call cpu_detect_features
    test eax, ~(CPU_FEATURE_AVX | CPU_FEATURE_AVX2 | CPU_FEATURE_FMA)
    jnz fail
    test eax, CPU_FEATURE_AVX
    jnz .cases
    test eax, eax
    jnz fail
.cases:
    lea r15, [cases]
    lea r14, [cases_end]
.scenario:
    mov dword [probes], 0
    call cpu_detect_features_mock
    cmp eax, [r15 + FeatureCase.features]
    jne fail
    mov eax, [probes]
    cmp eax, [r15 + FeatureCase.probes]
    jne fail
    mov r11, PRESERVED_RBX
    cmp rbx, r11
    jne fail
    add r15, FeatureCase_size
    cmp r15, r14
    jb .scenario

    mov eax, SYS_write
    mov edi, 1
    lea rsi, [passed]
    mov edx, passed_len
    syscall
    xor edi, edi
    jmp exit

; Sondas de teste reproduzem somente os registradores alterados pela
; instrução correspondente. Qualquer folha ou ordem inesperada falha.
cpu_test_cpuid:
    test ecx, ecx
    jnz fail
    xor ebx, ebx
    xor edx, edx
    cmp eax, 0
    je .leaf0
    cmp eax, 1
    je .leaf1
    cmp eax, 7
    jne fail
    cmp dword [probes], 3
    jne fail
    cmp dword [r15 + FeatureCase.max_leaf], 7
    jb fail
    mov ebx, [r15 + FeatureCase.leaf7_ebx]
    jmp .record
.leaf0:
    cmp dword [probes], 0
    jne fail
    mov eax, [r15 + FeatureCase.max_leaf]
    jmp .record
.leaf1:
    cmp dword [probes], 1
    jne fail
    cmp dword [r15 + FeatureCase.max_leaf], 1
    jb fail
    mov ecx, [r15 + FeatureCase.leaf1_ecx]
.record:
    inc dword [probes]
    ret

cpu_test_xgetbv:
    test ecx, ecx
    jnz fail
    cmp dword [probes], 2
    jne fail
    cmp dword [r15 + FeatureCase.probes], 3
    jb fail
    mov eax, [r15 + FeatureCase.xcr0_low]
    mov edx, [r15 + FeatureCase.xcr0_high]
    inc dword [probes]
    ret

fail:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [failed]
    mov edx, failed_len
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall
