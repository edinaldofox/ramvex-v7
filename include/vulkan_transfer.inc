%include "vulkan_abi.inc"

VKT_MAX_CAPACITY equ 16 * 1024 * 1024
VKT_MAX_DEVICES equ 32

struc VulkanGpu
 .physical_device: resq 1
 .queue_family: resd 1
 .vendor_id: resd 1
 .device_id: resd 1
 .device_name: resb VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
 .api_version: resd 1
endstruc

struc VulkanTransferBuffer
 .handle: resq 1
 .memory: resq 1
 .mapped: resq 1
endstruc

; O chamador zera o descritor e mantém sua posse exclusiva.
struc VulkanTransfer
 .instance: resq 1
 .physical_device: resq 1
 .device: resq 1
 .queue: resq 1
 .command_pool: resq 1
 .command_buffer: resq 1
 .fence: resq 1
 .upload: resb VulkanTransferBuffer_size
 .download: resb VulkanTransferBuffer_size
 .capacity: resq 1
 .download_capacity: resq 1
 .pending_length: resq 1
 .device_lost: resd 1
 .queue_family: resd 1
 .vendor_id: resd 1
 .device_id: resd 1
 .device_name: resb VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
 .shared_device: resq 1 ; proprietário da instância, dispositivo e fila, ou zero
endstruc

; Inicializa estruturas com sType no primeiro dword. Altera rdi, rcx e rax.
%macro vkt_init_info 3
    lea rdi, [%1]
    mov ecx, %2_size / 8
    xor eax, eax
    rep stosq
    mov dword [%1], %3
%endmacro

; Consulta a perda local e a do dispositivo emprestado. Altera rax.
%macro vkt_check_device_lost 2
    cmp dword [%1 + VulkanTransfer.device_lost], 0
    jne %2
    mov rax, [%1 + VulkanTransfer.shared_device]
    test rax, rax
    jz %%ready
    cmp dword [rax + VulkanTransfer.device_lost], 0
    jne %2
%%ready:
%endmacro

; eax = VkResult. Propaga a perda ao dispositivo lógico. Altera rdx.
%macro vkt_record_device_lost 1
    cmp eax, VK_ERROR_DEVICE_LOST
    jne %%done
    mov dword [%1 + VulkanTransfer.device_lost], 1
    mov rdx, [%1 + VulkanTransfer.shared_device]
    test rdx, rdx
    jz %%done
    mov dword [rdx + VulkanTransfer.device_lost], 1
%%done:
%endmacro
