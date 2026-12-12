bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vk_transfer_init_on_device, vk_transfer_submit, vk_transfer_collect, vk_transfer_destroy
extern __real_vkWaitForFences
global _start, __wrap_vkWaitForFences:function

WARMUP equ 3
REPETITIONS equ 40
WAIT_NS equ 5000000000
CONTEXTS equ 2

section .rodata
align 8
sizes: dq 4096, 65536, 1048576, VKT_MAX_CAPACITY, 0
usage: db "Uso: vulkan_copy_bench [--fence] <indice GPU> [segundo indice GPU]", 10
usage_len equ $ - usage
failure: db "Falha no benchmark de cópia Vulkan. Confira os índices em gpu-info.", 10
failure_len equ $ - failure
fence_option: db "--fence", 0
fence_option_len equ $ - fence_option
device_label: db "GPU Vulkan: "
device_label_len equ $ - device_label
newline: db 10

section .bss
alignb 64
source: resb CONTEXTS * VKT_MAX_CAPACITY
output: resb CONTEXTS * VKT_MAX_CAPACITY
contexts: resb CONTEXTS * VulkanTransfer_size
indices: resd CONTEXTS
opened: resd 1
measure_fence: resb 1
alignb 8
clock_reading: resq 2
started_at: resq 1
submitted_at: resq 1
sample:
    .repetition: resq 1
    .bytes: resq 1
    .devices: resq 1
    .submit_ns: resq 1
    .collect_ns: resq 1
    .fence_ns: resq 1
sample_bytes equ sample.fence_ns - sample
sample_with_fence_bytes equ $ - sample

section .text

; Um slot possui contexto, origem e saída exclusivos durante a rodagem.
%macro slot 2
    imul rdi, rbx, VulkanTransfer_size
    lea rax, [contexts]
    add rdi, rax
    imul rsi, rbx, VKT_MAX_CAPACITY
    lea rax, [%1]
    add rsi, rax
    mov rdx, %2
%endmacro

_start:
    mov r12, [rsp]
    dec r12
    cmp r12, 1
    jb .usage
    lea r13, [rsp + 16]
    mov rsi, [r13]
    lea rdi, [fence_option]
    mov ecx, fence_option_len
    repe cmpsb
    jne .indices
    mov byte [measure_fence], 1
    add r13, 8
    dec r12
    jz .usage
.indices:
    cmp r12, CONTEXTS
    ja .usage
    mov [sample.devices], r12
    mov rdi, [r13]
    call parse_index
    test eax, eax
    js .usage
    mov [indices], eax
    cmp r12, 1
    je .start
    mov rdi, [r13 + 8]
    call parse_index
    test eax, eax
    js .usage
    cmp eax, [indices]
    je .usage
    mov [indices + 4], eax

.start:
    xor ebx, ebx
.open:
    slot source, VKT_MAX_CAPACITY
    mov rsi, rdx
    lea rax, [indices]
    mov edx, [rax + rbx * 4]
    call vk_transfer_init_on_device
    test rax, rax
    jnz .failure
    inc dword [opened]
    cmp byte [measure_fence], 0
    je .source
    slot source, 0
    call print_device
.source:
    slot source, VKT_MAX_CAPACITY
    mov rdi, rsi
    mov eax, ebx
    mov ecx, VKT_MAX_CAPACITY / 4
.fill:
    imul eax, eax, 1664525
    add eax, 1013904223
    stosd
    dec ecx
    jnz .fill
    inc rbx
    cmp rbx, r12
    jb .open

    lea r13, [sizes]
.size:
    mov r14, [r13]
    test r14, r14
    jz .success
    mov [sample.bytes], r14
    mov r15d, 1
.repeat:
    xor ebx, ebx
.mark:
    slot source, r14
    mov eax, r15d
    xor eax, ebx
    mov [rsi], eax
    inc rbx
    cmp rbx, r12
    jb .mark

    call timestamp
    test rax, rax
    js .failure
    mov [started_at], rax
    xor ebx, ebx
.submit:
    slot source, r14
    call vk_transfer_submit
    test rax, rax
    jnz .failure
    inc rbx
    cmp rbx, r12
    jb .submit
    call timestamp
    test rax, rax
    js .failure
    mov [submitted_at], rax
    sub rax, [started_at]
    jc .failure
    mov [sample.submit_ns], rax
    mov qword [sample.fence_ns], 0
    xor ebx, ebx
.collect:
    slot output, r14
    mov rcx, WAIT_NS
    call vk_transfer_collect
    test rax, rax
    jnz .failure
    inc rbx
    cmp rbx, r12
    jb .collect
    call timestamp
    test rax, rax
    js .failure
    sub rax, [submitted_at]
    jc .failure
    mov [sample.collect_ns], rax

    xor ebx, ebx
.verify:
    imul rax, rbx, VKT_MAX_CAPACITY
    lea rsi, [source]
    lea rdi, [output]
    add rsi, rax
    add rdi, rax
    mov rcx, r14
    repe cmpsb
    jne .failure
    inc rbx
    cmp rbx, r12
    jb .verify
    cmp r15d, WARMUP
    jbe .next
    lea rax, [r15 - WARMUP]
    mov [sample.repetition], rax
    lea rsi, [sample]
    mov edx, sample_bytes
    mov eax, sample_with_fence_bytes
    cmp byte [measure_fence], 0
    cmovne edx, eax
    call write_sample
    test eax, eax
    jnz .failure
.next:
    inc r15d
    cmp r15d, WARMUP + REPETITIONS
    jbe .repeat
    add r13, 8
    jmp .size

.success:
    xor r12d, r12d
    jmp .close_all
.failure:
    mov r12d, 1
.close_all:
    xor ebx, ebx
.close:
    cmp ebx, [opened]
    jae .closed
    slot source, 0
    call vk_transfer_destroy
    test rax, rax
    jz .closed_slot
    mov r12d, 1
.closed_slot:
    inc ebx
    jmp .close
.closed:
    test r12d, r12d
    jz .exit
    lea rsi, [failure]
    mov edx, failure_len
    jmp .diagnostic
.usage:
    mov r12d, 2
    lea rsi, [usage]
    mov edx, usage_len
.diagnostic:
    mov eax, SYS_write
    mov edi, 2
    syscall
.exit:
    mov eax, SYS_exit
    mov edi, r12d
    syscall

; RDI = argumento terminado em NUL. EAX = índice ou -1.
parse_index:
    xor eax, eax
    cmp byte [rdi], 0
    je .invalid
.digit:
    movzx edx, byte [rdi]
    sub edx, '0'
    cmp edx, 9
    ja .invalid
    lea eax, [rax + rax * 4]
    lea eax, [rdx + rax * 2]
    cmp eax, VKT_MAX_DEVICES
    jae .invalid
    inc rdi
    cmp byte [rdi], 0
    jne .digit
    ret
.invalid:
    mov eax, -1
    ret

timestamp:
    mov eax, SYS_clock_gettime
    mov edi, CLOCK_MONOTONIC
    lea rsi, [clock_reading]
    syscall
    test rax, rax
    js .return
    imul rax, [clock_reading], 1000000000
    add rax, [clock_reading + 8]
.return:
    ret

; Instrumentação somente no benchmark. Mede a espera real pelo loader
; dentro da coleta, sem esperar a mesma fence duas vezes.
__wrap_vkWaitForFences:
    cmp byte [measure_fence], 0
    jne .timed
    jmp __real_vkWaitForFences wrt ..plt
.timed:
    push rbx
    push rdi
    push rsi
    push rdx
    push rcx
    push r8
    sub rsp, 8
    call timestamp
    mov rbx, rax
    add rsp, 8
    pop r8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    call __real_vkWaitForFences wrt ..plt
    push rax
    sub rsp, 8
    call timestamp
    test rbx, rbx
    js .clock_error
    test rax, rax
    js .clock_error
    sub rax, rbx
    jc .clock_error
    add [sample.fence_ns], rax
    jmp .restore
.clock_error:
    ; O benchmark já trata resultados negativos como falha da coleta.
    mov qword [rsp + 8], -EIO
.restore:
    add rsp, 8
    pop rax
    pop rbx
    ret

; RDI = contexto aberto. O diagnóstico fica separado do fluxo binário.
print_device:
    lea r8, [rdi + VulkanTransfer.device_name]
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [device_label]
    mov edx, device_label_len
    syscall
    mov rsi, r8
    xor edx, edx
.length:
    cmp edx, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
    jae .name
    cmp byte [rsi + rdx], 0
    je .name
    inc edx
    jmp .length
.name:
    mov eax, SYS_write
    syscall
    mov eax, SYS_write
    lea rsi, [newline]
    mov edx, 1
    syscall
    ret

; RSI = amostra, RDX = tamanho. Registra fora do intervalo medido.
write_sample:
    mov eax, SYS_write
    mov edi, 1
    syscall
    cmp rax, -EINTR
    je write_sample
    test rax, rax
    jle .failed
    add rsi, rax
    sub rdx, rax
    jnz write_sample
    xor eax, eax
    ret
.failed:
    mov eax, 1
    ret
