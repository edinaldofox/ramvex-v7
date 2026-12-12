bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vkCreateInstance, vkEnumeratePhysicalDevices, vkGetPhysicalDeviceProperties
extern vkGetPhysicalDeviceQueueFamilyProperties, vkCreateDevice, vkGetDeviceQueue
extern vkGetPhysicalDeviceMemoryProperties, vkCreateBuffer, vkGetBufferMemoryRequirements
extern vkAllocateMemory, vkBindBufferMemory, vkMapMemory
global vkt_open_device:function, vkt_create_buffer:function

VKT_MAX_DEVICES equ 32
VKT_MAX_QUEUE_FAMILIES equ 128

struc DeviceEnumeration
 .properties: resb VkPhysicalDeviceProperties_size
 .devices: resq VKT_MAX_DEVICES
 .families: resb VKT_MAX_QUEUE_FAMILIES * VkQueueFamilyProperties_size
 .device_count: resd 1
 .family_count: resd 1
endstruc

struc BufferCreation
 .buffer_info: resb VkBufferCreateInfo_size
 .requirements: resb VkMemoryRequirements_size
 .memory_properties: resb VkPhysicalDeviceMemoryProperties_size
 .allocation_info: resb VkMemoryAllocateInfo_size
 .result: resq 1
endstruc

DEVICE_RESULT equ VkDeviceQueueCreateInfo_size + VkDeviceCreateInfo_size
DEVICE_FRAME_SIZE equ DEVICE_RESULT + 16

section .rodata
align 8
instance_info: dd VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
    times (VkInstanceCreateInfo_size - 4) db 0
queue_priority: dd 1.0

section .text

; rdi = contexto em inicialização. eax = VkResult ou -errno.
; Cria instância e dispositivo de uma GPU com uma fila de cópia.
; Os recursos adquiridos ficam no contexto para limpeza pelo chamador.
vkt_open_device:
    push rbx
    sub rsp, DEVICE_FRAME_SIZE
    mov rbx, rdi
    lea rdi, [instance_info]
    xor esi, esi
    lea rdx, [rsp + DEVICE_RESULT]
    call vkCreateInstance wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + DEVICE_RESULT]
    mov [rbx + VulkanTransfer.instance], rax

    mov rdi, rbx
    call choose_device
    test eax, eax
    jnz .return

    vkt_init_info rsp, VkDeviceQueueCreateInfo, VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO
    mov eax, [rbx + VulkanTransfer.queue_family]
    mov [rsp + VkDeviceQueueCreateInfo.queueFamilyIndex], eax
    mov dword [rsp + VkDeviceQueueCreateInfo.queueCount], 1
    lea rax, [queue_priority]
    mov [rsp + VkDeviceQueueCreateInfo.pQueuePriorities], rax

    vkt_init_info rsp + VkDeviceQueueCreateInfo_size, VkDeviceCreateInfo, VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO
    lea rsi, [rsp + VkDeviceQueueCreateInfo_size]
    mov dword [rsi + VkDeviceCreateInfo.queueCreateInfoCount], 1
    mov [rsi + VkDeviceCreateInfo.pQueueCreateInfos], rsp
    mov rdi, [rbx + VulkanTransfer.physical_device]
    xor edx, edx
    lea rcx, [rsp + DEVICE_RESULT]
    call vkCreateDevice wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + DEVICE_RESULT]
    mov [rbx + VulkanTransfer.device], rax

    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, [rbx + VulkanTransfer.queue_family]
    xor edx, edx
    lea rcx, [rbx + VulkanTransfer.queue]
    call vkGetDeviceQueue wrt ..plt
    xor eax, eax
.return:
    add rsp, DEVICE_FRAME_SIZE
    pop rbx
    ret

; rdi = contexto. eax = 0, -ENODEV ou VkResult da enumeração.
; Filtra dispositivos CPU e seleciona uma família com operações de cópia.
choose_device:
    push rbx
    push r12
    push r13
    sub rsp, DeviceEnumeration_size
    mov rbx, rdi
    mov rdi, [rbx + VulkanTransfer.instance]
    lea rsi, [rsp + DeviceEnumeration.device_count]
    mov dword [rsi], VKT_MAX_DEVICES
    lea rdx, [rsp + DeviceEnumeration.devices]
    call vkEnumeratePhysicalDevices wrt ..plt
    test eax, eax
    jnz .return

    xor r12d, r12d
.next_device:
    cmp r12d, [rsp + DeviceEnumeration.device_count]
    jae .missing
    mov r13, [rsp + DeviceEnumeration.devices + r12 * 8]
    inc r12d
    mov rdi, r13
    lea rsi, [rsp + DeviceEnumeration.properties]
    call vkGetPhysicalDeviceProperties wrt ..plt
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.deviceType]
    cmp eax, VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU
    jb .next_device
    cmp eax, VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU
    ja .next_device

    mov rdi, r13
    lea rsi, [rsp + DeviceEnumeration.family_count]
    mov dword [rsi], VKT_MAX_QUEUE_FAMILIES
    lea rdx, [rsp + DeviceEnumeration.families]
    call vkGetPhysicalDeviceQueueFamilyProperties wrt ..plt
    xor ecx, ecx
    lea rdx, [rsp + DeviceEnumeration.families]
.next_family:
    cmp ecx, [rsp + DeviceEnumeration.family_count]
    jae .next_device
    cmp dword [rdx + VkQueueFamilyProperties.queueCount], 0
    je .advance
    test dword [rdx + VkQueueFamilyProperties.queueFlags], VK_QUEUE_TRANSFER_BIT | VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT
    jnz .found
.advance:
    inc ecx
    add rdx, VkQueueFamilyProperties_size
    jmp .next_family
.found:
    mov [rbx + VulkanTransfer.physical_device], r13
    mov [rbx + VulkanTransfer.queue_family], ecx
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.vendorID]
    mov [rbx + VulkanTransfer.vendor_id], eax
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.deviceID]
    mov [rbx + VulkanTransfer.device_id], eax
    lea rsi, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.deviceName]
    lea rdi, [rbx + VulkanTransfer.device_name]
    mov ecx, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
    rep movsb
    xor eax, eax
    jmp .return
.missing:
    mov eax, -ENODEV
.return:
    add rsp, DeviceEnumeration_size
    pop r13
    pop r12
    pop rbx
    ret

; rdi = contexto, rsi = buffer zerado, rdx = bytes, ecx = uso Vulkan.
; eax = VkResult. O buffer tem alocação própria e mapa persistente integral.
; Os recursos adquiridos ficam no descritor para limpeza pelo chamador.
vkt_create_buffer:
    push rbx
    push r12
    push r13
    sub rsp, BufferCreation_size
    mov rbx, rdi
    mov r12, rsi
    mov r13d, ecx
    vkt_init_info rsp + BufferCreation.buffer_info, VkBufferCreateInfo, VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
    lea rsi, [rsp + BufferCreation.buffer_info]
    mov [rsi + VkBufferCreateInfo.size], rdx
    mov [rsi + VkBufferCreateInfo.usage], r13d
    mov rdi, [rbx + VulkanTransfer.device]
    xor edx, edx
    lea rcx, [rsp + BufferCreation.result]
    call vkCreateBuffer wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + BufferCreation.result]
    mov [r12 + VulkanTransferBuffer.handle], rax

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [r12 + VulkanTransferBuffer.handle]
    lea rdx, [rsp + BufferCreation.requirements]
    call vkGetBufferMemoryRequirements wrt ..plt
    mov rdi, [rbx + VulkanTransfer.physical_device]
    lea rsi, [rsp + BufferCreation.memory_properties]
    call vkGetPhysicalDeviceMemoryProperties wrt ..plt

    lea rsi, [rsp + BufferCreation.memory_properties]
    mov eax, [rsp + BufferCreation.requirements + VkMemoryRequirements.memoryTypeBits]
    xor r13d, r13d
.memory_type:
    cmp r13d, [rsi + VkPhysicalDeviceMemoryProperties.memoryTypeCount]
    jae .missing
    bt eax, r13d
    jnc .next_type
    test dword [rsi + r13 * VkMemoryType_size + VkPhysicalDeviceMemoryProperties.memoryTypes + VkMemoryType.propertyFlags], VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
    jnz .allocate
.next_type:
    inc r13d
    jmp .memory_type

.allocate:
    vkt_init_info rsp + BufferCreation.allocation_info, VkMemoryAllocateInfo, VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
    lea rsi, [rsp + BufferCreation.allocation_info]
    mov rax, [rsp + BufferCreation.requirements + VkMemoryRequirements.size]
    mov [rsi + VkMemoryAllocateInfo.allocationSize], rax
    mov [rsi + VkMemoryAllocateInfo.memoryTypeIndex], r13d
    mov rdi, [rbx + VulkanTransfer.device]
    xor edx, edx
    lea rcx, [rsp + BufferCreation.result]
    call vkAllocateMemory wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + BufferCreation.result]
    mov [r12 + VulkanTransferBuffer.memory], rax

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [r12 + VulkanTransferBuffer.handle]
    mov rdx, [r12 + VulkanTransferBuffer.memory]
    xor ecx, ecx
    call vkBindBufferMemory wrt ..plt
    test eax, eax
    jnz .return

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [r12 + VulkanTransferBuffer.memory]
    xor edx, edx
    mov rcx, VK_WHOLE_SIZE
    xor r8d, r8d
    lea r9, [rsp + BufferCreation.result]
    call vkMapMemory wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + BufferCreation.result]
    mov [r12 + VulkanTransferBuffer.mapped], rax
    xor eax, eax
    jmp .return
.missing:
    mov eax, VK_ERROR_FEATURE_NOT_PRESENT
.return:
    add rsp, BufferCreation_size
    pop r13
    pop r12
    pop rbx
    ret
