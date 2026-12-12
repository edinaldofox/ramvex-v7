bits 64

%include "cpu_features.inc"

global cpu_detect_features:function

CPUID_FMA equ 1 << 12
CPUID_XSAVE equ 1 << 26
CPUID_OSXSAVE equ 1 << 27
CPUID_AVX equ 1 << 28
CPUID_AVX_REQUIRED equ CPUID_XSAVE | CPUID_OSXSAVE | CPUID_AVX
CPUID_AVX2 equ 1 << 5
XCR0_AVX_STATE equ (1 << 1) | (1 << 2)

section .text

; Sem argumentos. EAX recebe bits CPU_FEATURE_* disponíveis para a thread.
; Usa apenas registradores voláteis e preserva RBX pela ABI SysV AMD64.
; A sondagem não aloca memória, não faz syscalls e independe de estado global.
cpu_detect_features:
    push rbx
    xor eax, eax
    xor ecx, ecx
    cpuid
    mov r8d, eax
    cmp r8d, 1
    jb .unavailable

    mov eax, 1
    xor ecx, ecx
    cpuid
    mov r9d, ecx
    and ecx, CPUID_AVX_REQUIRED
    cmp ecx, CPUID_AVX_REQUIRED
    jne .unavailable

    xor ecx, ecx
    xgetbv
    and eax, XCR0_AVX_STATE
    cmp eax, XCR0_AVX_STATE
    jne .unavailable

    mov r10d, CPU_FEATURE_AVX
    test r9d, CPUID_FMA
    jz .check_avx2
    or r10d, CPU_FEATURE_FMA
.check_avx2:
    cmp r8d, 7
    jb .available
    mov eax, 7
    xor ecx, ecx
    cpuid
    test ebx, CPUID_AVX2
    jz .available
    or r10d, CPU_FEATURE_AVX2
.available:
    mov eax, r10d
    pop rbx
    ret
.unavailable:
    xor eax, eax
    pop rbx
    ret
