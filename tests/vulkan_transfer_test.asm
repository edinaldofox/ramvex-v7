bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vk_transfer_init, vk_transfer_init_on_device, vk_transfer_submit, vk_transfer_collect, vk_transfer_destroy
global _start

CAPACITY equ 65539
WAIT_NS equ 5000000000
GUARD equ 0xa5

%macro set_case 1
    section .rodata
    %%message: db "Falha no Vulkan em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro submit 2
    lea rdi, [transfer]
    lea rsi, [%1]
    mov rdx, %2
    call vk_transfer_submit
%endmacro

%macro collect 2
    lea rdi, [transfer]
    lea rsi, [output]
    mov rdx, %1
    mov rcx, %2
    call vk_transfer_collect
%endmacro

section .rodata
align 8
sizes: dq 1, 3, 4096, 4097, CAPACITY, 17, CAPACITY, 31
size_count equ ($ - sizes) / 8
passed: db "RAMVEX: oito transferências Vulkan verificadas byte a byte", 10
passed_len equ $ - passed
failure_passed: db "RAMVEX: falha Vulkan controlada e contexto liberado", 10
failure_passed_len equ $ - failure_passed
device_label: db "GPU Vulkan: "
device_label_len equ $ - device_label
newline: db 10
hex_digits: db "0123456789abcdef"

section .data
hex_status: db "rax=0x"
hex_value: times 16 db '0'
    db 10
hex_status_len equ $ - hex_status

section .bss
alignb 8
transfer: resb VulkanTransfer_size
input: resb CAPACITY
expected: resb CAPACITY
output_guard: resb 1
output: resb CAPACITY + 1
require_timeout: resb 1
observed_timeout: resb 1

section .text
_start:
    set_case "argumentos do teste"
    mov r13d, -1
    cmp qword [rsp], 1
    je .validate
    mov rax, [rsp + 16]
    cmp qword [rsp], 2
    je .one_arg
    check_eq qword [rsp], 3
    check_eq word [rax], 't'
    mov byte [require_timeout], 1
    mov rax, [rsp + 24]
    jmp .index
.one_arg:
    cmp word [rax], 't'
    jne .failure_case
    mov byte [require_timeout], 1
    jmp .validate
.failure_case:
    mov r12, -ENODEV
    cmp word [rax], 'n'
    je .expect_init_failure
    cmp word [rax], 'm'
    jne .index
    mov r12, VK_ERROR_OUT_OF_DEVICE_MEMORY
.expect_init_failure:
    lea rdi, [transfer]
    mov esi, CAPACITY
    call vk_transfer_init
    check_eq rax, r12
    call check_cleared
    lea rsi, [failure_passed]
    mov edx, failure_passed_len
    jmp success

.index:
    cmp byte [rax], 0
    je fail
    xor r13d, r13d
.digit:
    movzx edx, byte [rax]
    sub edx, '0'
    cmp edx, 9
    ja fail
    imul r13d, r13d, 10
    add r13d, edx
    cmp r13d, VKT_MAX_DEVICES
    jae fail
    inc rax
    cmp byte [rax], 0
    jne .digit

.validate:
    set_case "argumentos e capacidade"
    submit input, 1
    check_eq rax, -EINVAL
    lea rdi, [transfer]
    xor esi, esi
    call vk_transfer_init
    check_eq rax, -EINVAL
    lea rdi, [transfer]
    mov esi, VKT_MAX_CAPACITY + 1
    call vk_transfer_init
    check_eq rax, -ENOSPC
    call check_cleared

    set_case "inicialização Vulkan"
    lea rdi, [transfer]
    mov esi, CAPACITY
    mov edx, r13d
    test edx, edx
    js .default_device
    call vk_transfer_init_on_device
    jmp .initialized
.default_device:
    call vk_transfer_init
.initialized:
    check_eq rax, VK_SUCCESS
    lea rdi, [transfer]
    mov esi, CAPACITY
    call vk_transfer_init
    check_eq rax, -EBUSY
    call print_device
    mov r12, [transfer + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    mov r13, [transfer + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    cmp r12, r13
    je fail

    set_case "validação antes da submissão"
    collect CAPACITY, 0
    check_eq rax, -ENOENT
    submit input, 0
    check_eq rax, -EINVAL
    submit input, CAPACITY + 1
    check_eq rax, -ENOSPC
    lea rdi, [transfer]
    mov rsi, -4
    mov edx, 5
    call vk_transfer_submit
    check_eq rax, -EOVERFLOW

    xor r15d, r15d
.cycle:
    set_case "submissão e faixa ocupada"
    lea rax, [sizes]
    mov r14, [rax + r15 * 8]
    lea rdi, [input]
    lea rsi, [expected]
    imul eax, r15d, 19
    mov ecx, r14d
.generate:
    mov [rdi], al
    mov [rsi], al
    inc eax
    inc rdi
    inc rsi
    dec ecx
    jnz .generate
    lea rdi, [output_guard]
    mov eax, GUARD
    mov ecx, CAPACITY + 2
    rep stosb

    submit input, r14
    check_eq rax, VK_SUCCESS
    check_eq qword [transfer + VulkanTransfer.pending_length], r14
    ; A origem do chamador pode mudar após a submissão, mesmo com a faixa ocupada.
    lea rdi, [input]
    mov rcx, r14
    mov al, GUARD
    rep stosb
    submit input, r14
    check_eq rax, -EBUSY
    lea rdx, [r14 - 1]
    lea rdi, [transfer]
    lea rsi, [output]
    xor ecx, ecx
    call vk_transfer_collect
    check_eq rax, -ENOSPC
    check_eq byte [output], GUARD
    check_eq qword [transfer + VulkanTransfer.pending_length], r14

    set_case "fence e leitura dos bytes"
    collect CAPACITY, 0
    cmp eax, VK_TIMEOUT
    jne .collected
    mov byte [observed_timeout], 1
    check_eq byte [output], GUARD
    check_eq qword [transfer + VulkanTransfer.pending_length], r14
    submit input, r14
    check_eq rax, -EBUSY
    collect CAPACITY, WAIT_NS
.collected:
    check_eq rax, VK_SUCCESS
    check_eq qword [transfer + VulkanTransfer.pending_length], 0
    check_eq qword [transfer + VulkanTransfer.upload + VulkanTransferBuffer.mapped], r12
    check_eq qword [transfer + VulkanTransfer.download + VulkanTransferBuffer.mapped], r13
    lea rsi, [expected]
    lea rdi, [output]
    mov rcx, r14
    repe cmpsb
    jne fail
    check_eq byte [rdi], GUARD
    check_eq byte [output_guard], GUARD
    inc r15d
    cmp r15d, size_count
    jb .cycle

    mov al, [require_timeout]
    cmp [observed_timeout], al
    jb fail
    set_case "espera e destruição de transferência pendente"
    submit input, 3
    check_eq rax, VK_SUCCESS
    lea rdi, [transfer]
    call vk_transfer_destroy
    check_eq rax, VK_SUCCESS
    call check_cleared
    lea rdi, [transfer]
    call vk_transfer_destroy
    check_eq rax, VK_SUCCESS

    lea rsi, [passed]
    mov edx, passed_len
success:
    mov eax, SYS_write
    mov edi, 1
    syscall
    xor edi, edi
    jmp exit

check_cleared:
    lea rdi, [transfer]
    xor eax, eax
    mov ecx, VulkanTransfer_size / 8
    repe scasq
    jne fail
    ret

print_device:
    mov eax, SYS_write
    mov edi, 1
    lea rsi, [device_label]
    mov edx, device_label_len
    syscall
    lea rsi, [transfer + VulkanTransfer.device_name]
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
    mov edi, 1
    syscall
    mov eax, SYS_write
    mov edi, 1
    lea rsi, [newline]
    mov edx, 1
    syscall
    ret

fail:
    mov r12, rax
    mov eax, SYS_write
    mov edi, 2
    mov rsi, rbx
    mov edx, ebp
    syscall
    lea rdi, [hex_value + 15]
    lea rsi, [hex_digits]
    mov ecx, 16
.hex:
    mov rax, r12
    and eax, 15
    mov al, [rsi + rax]
    mov [rdi], al
    shr r12, 4
    dec rdi
    dec ecx
    jnz .hex
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [hex_status]
    mov edx, hex_status_len
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall
