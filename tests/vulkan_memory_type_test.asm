bits 64
default rel

%include "linux.inc"
%include "vulkan_abi.inc"

extern vkt_select_host_memory
global _start

VISIBLE equ VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
CACHED equ VK_MEMORY_PROPERTY_HOST_CACHED_BIT
COHERENT equ VK_MEMORY_PROPERTY_HOST_COHERENT_BIT

section .data
align 8
properties: dd 5
    dd CACHED, 0 ; sem acesso pelo host
    dd VISIBLE | COHERENT, 0
    dd VISIBLE | CACHED, 0
    dd VISIBLE | CACHED | COHERENT, 0
    dd VISIBLE, 0
    times (VkPhysicalDeviceMemoryProperties_size - ($ - properties)) db 0

section .text

%macro check 4
    lea rdi, [properties]
    mov esi, %1
    mov edx, %2
    call vkt_select_host_memory
    cmp eax, %3
    jne .fail
    cmp edx, %4
    jne .fail
%endmacro

_start:
    check 0x1f, 0, 1, 1
    check 0x1f, CACHED, 2, 1
    check 0x1f, CACHED | COHERENT, 3, 1
    check 0x1b, CACHED, 3, 1
    check 0x13, CACHED, 1, 1
    check 0x01, CACHED, -1, -1
    check 0x00, CACHED, -1, -1

    mov dword [properties], VK_MAX_MEMORY_TYPES
    mov dword [properties + VkPhysicalDeviceMemoryProperties.memoryTypes + 31 * VkMemoryType_size], VISIBLE | CACHED
    check 0x80000002, CACHED, 31, 1
    mov dword [properties], VK_MAX_MEMORY_TYPES + 1
    check 0xffffffff, CACHED, -1, -1
    xor edi, edi
    jmp .exit
.fail:
    mov edi, 1
.exit:
    mov eax, SYS_exit
    syscall

section .note.GNU-stack noalloc noexec nowrite progbits
