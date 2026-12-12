bits 64
default rel

%include "cpu_features.inc"
%include "linux.inc"

extern cpu_detect_features, cli_write_stdout
global cpu_info_cli:function

section .rodata
report: db "avx="
avx_digit: db "0", 10
    db "avx2="
avx2_digit: db "0", 10
    db "fma="
fma_digit: db "0", 10
report_size equ $ - report
usage: db "Uso: ramvex cpu-info", 10
usage_size equ $ - usage

section .text

; rsi = quantidade de argumentos após cpu-info. EAX recebe o status da CLI.
cpu_info_cli:
    test rsi, rsi
    jnz .usage
    sub rsp, 24
    call cpu_detect_features
    mov edx, eax
    mov rdi, rsp
    lea rsi, [report]
    mov ecx, report_size
    rep movsb

    test edx, CPU_FEATURE_AVX
    setnz al
    add al, '0'
    mov [rsp + avx_digit - report], al
    test edx, CPU_FEATURE_AVX2
    setnz al
    add al, '0'
    mov [rsp + avx2_digit - report], al
    test edx, CPU_FEATURE_FMA
    setnz al
    add al, '0'
    mov [rsp + fma_digit - report], al

    mov rsi, rsp
    mov edx, report_size
    call cli_write_stdout
    test rax, rax
    setnz al
    movzx eax, al
    add rsp, 24
    ret
.usage:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [usage]
    mov edx, usage_size
    syscall
    mov eax, 2
    ret
