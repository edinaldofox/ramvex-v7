bits 64
default rel

%include "vulkan_abi.inc"

extern dlsym
global vkGetPhysicalDeviceProperties:function
%ifdef FAIL_ALLOC
global vkAllocateMemory:function
%endif

%ifndef STORAGE_RANGE
%define STORAGE_RANGE 16384
%endif

section .rodata
properties_name: db "vkGetPhysicalDeviceProperties", 0
%ifdef FAIL_ALLOC
allocation_name: db "vkAllocateMemory", 0
%endif

section .bss
%ifdef FAIL_ALLOC
allocation_calls: resd 1
%endif

section .text

; Reduz os limites anunciados, mantendo a execução no driver real.
vkGetPhysicalDeviceProperties:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov rdi, -1
    lea rsi, [properties_name]
    call dlsym wrt ..plt
    test rax, rax
    jz unexpected
    mov rdi, rbx
    mov rsi, r12
    call rax
    mov ecx, [r12 + VkPhysicalDeviceProperties.limits + VkPhysicalDeviceLimits.maxStorageBufferRange]
    mov eax, STORAGE_RANGE
    cmp eax, ecx
    cmova eax, ecx
    mov [r12 + VkPhysicalDeviceProperties.limits + VkPhysicalDeviceLimits.maxStorageBufferRange], eax
%ifdef ALLOCATION_LIMIT
    mov dword [r12 + VkPhysicalDeviceProperties.limits + VkPhysicalDeviceLimits.maxMemoryAllocationCount], ALLOCATION_LIMIT
%endif
    add rsp, 8
    pop r12
    pop rbx
    ret

%ifdef FAIL_ALLOC
vkAllocateMemory:
    inc dword [allocation_calls]
    cmp dword [allocation_calls], FAIL_ALLOC
    jne .forward
    mov eax, VK_ERROR_OUT_OF_DEVICE_MEMORY
    ret
.forward:
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp, 8
    mov rdi, -1
    lea rsi, [allocation_name]
    call dlsym wrt ..plt
    add rsp, 8
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    test rax, rax
    jz unexpected
    jmp rax
%endif

unexpected:
    mov eax, 60
    mov edi, 77
    syscall

section .note.GNU-stack noalloc noexec nowrite progbits
