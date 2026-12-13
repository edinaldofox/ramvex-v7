bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vkCreateInstance, vkEnumeratePhysicalDevices, vkGetPhysicalDeviceProperties
extern vkGetPhysicalDeviceQueueFamilyProperties, vkCreateDevice, vkGetDeviceQueue
extern vkGetPhysicalDeviceMemoryProperties, vkCreateBuffer, vkGetBufferMemoryRequirements
extern vkAllocateMemory, vkBindBufferMemory, vkMapMemory
global vkt_open_device:function, vkt_create_buffer:function, vkt_create_local_buffer:function
global vkt_create_instance:function, vkt_list_devices:function
global vkt_select_host_memory:function

VKT_MAX_QUEUE_FAMILIES equ 128

struc DeviceEnumeration
 .properties: resb VkPhysicalDeviceProperties_size
 .devices: resq VKT_MAX_DEVICES
 .families: resb VKT_MAX_QUEUE_FAMILIES * VkQueueFamilyProperties_size
 .device_count: resd 1
 .family_count: resd 1
 .queue_mask: resd 1
 .pad: resd 3
endstruc

struc BufferCreation
 .buffer_info: resb VkBufferCreateInfo_size
 .requirements: resb VkMemoryRequirements_size
 .memory_properties: resb VkPhysicalDeviceMemoryProperties_size
 .allocation_info: resb VkMemoryAllocateInfo_size
 .result: resq 1
 .preferred: resd 1
 .fallback: resd 1
 .required: resd 1
 .pad: resd 1
endstruc

DEVICE_RESULT equ VkDeviceQueueCreateInfo_size + VkDeviceCreateInfo_size
DEVICE_FRAME_SIZE equ DEVICE_RESULT + 16

section .rodata
align 8
instance_info: dd VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
    times (VkInstanceCreateInfo_size - 4) db 0
queue_priority: dd 1.0

section .text

; rdi = saída VkInstance. eax = VkResult. O chamador assume a posse da instância.
vkt_create_instance:
    mov rdx, rdi
    lea rdi, [instance_info]
    xor esi, esi
    jmp vkCreateInstance wrt ..plt

; rdi = contexto, esi = máscara de operações, edx = índice entre GPUs elegíveis.
; eax = VkResult ou -errno. Cria a instância e abre uma fila na GPU indicada.
; Os recursos adquiridos ficam no contexto para limpeza pelo chamador.
vkt_open_device:
    push rbx
    sub rsp, DEVICE_FRAME_SIZE
    mov rbx, rdi
    mov [rsp + DEVICE_RESULT + 8], esi
    mov [rsp + DEVICE_RESULT + 12], edx
    lea rdi, [rsp + DEVICE_RESULT]
    call vkt_create_instance
    test eax, eax
    jnz .return
    mov rax, [rsp + DEVICE_RESULT]
    mov [rbx + VulkanTransfer.instance], rax

    mov rdi, rbx
    mov esi, [rsp + DEVICE_RESULT + 8]
    mov edx, [rsp + DEVICE_RESULT + 12]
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

; rdi = contexto, esi = máscara, edx = índice. eax = 0, -ENODEV ou VkResult.
choose_device:
    push rbx
    push r12
    sub rsp, VKT_MAX_DEVICES * VulkanGpu_size + 8
    mov rbx, rdi
    mov r12d, edx
    mov rdi, [rbx + VulkanTransfer.instance]
    mov rdx, rsp
    call vkt_list_devices
    test eax, eax
    jnz .return
    cmp r12d, edx
    jae .missing
    imul r12, VulkanGpu_size
    lea rsi, [rsp + r12]
    mov rax, [rsi + VulkanGpu.physical_device]
    mov [rbx + VulkanTransfer.physical_device], rax
    mov eax, [rsi + VulkanGpu.queue_family]
    mov [rbx + VulkanTransfer.queue_family], eax
    mov eax, [rsi + VulkanGpu.vendor_id]
    mov [rbx + VulkanTransfer.vendor_id], eax
    mov eax, [rsi + VulkanGpu.device_id]
    mov [rbx + VulkanTransfer.device_id], eax
    lea rsi, [rsi + VulkanGpu.device_name]
    lea rdi, [rbx + VulkanTransfer.device_name]
    mov ecx, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
    rep movsb
    xor eax, eax
    jmp .return
.missing:
    mov eax, -ENODEV
.return:
    add rsp, VKT_MAX_DEVICES * VulkanGpu_size + 8
    pop r12
    pop rbx
    ret

; rdi = instância emprestada, esi = máscara, rdx = array de VKT_MAX_DEVICES VulkanGpu.
; eax = VkResult, edx = quantidade em caso de sucesso. Os handles dependem da instância.
; Preserva a ordem do loader e inclui somente GPUs com uma família elegível.
vkt_list_devices:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, DeviceEnumeration_size + 8
    mov rbx, rdx
    xor r14d, r14d
    mov [rsp + DeviceEnumeration.queue_mask], esi
    lea rsi, [rsp + DeviceEnumeration.device_count]
    mov dword [rsi], VKT_MAX_DEVICES
    lea rdx, [rsp + DeviceEnumeration.devices]
    call vkEnumeratePhysicalDevices wrt ..plt
    test eax, eax
    jnz .return

    xor r12d, r12d
.next_device:
    cmp r12d, [rsp + DeviceEnumeration.device_count]
    jae .done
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
    mov r8d, [rsp + DeviceEnumeration.queue_mask]
.next_family:
    cmp ecx, [rsp + DeviceEnumeration.family_count]
    jae .next_device
    cmp dword [rdx + VkQueueFamilyProperties.queueCount], 0
    je .advance
    test [rdx + VkQueueFamilyProperties.queueFlags], r8d
    jnz .found
.advance:
    inc ecx
    add rdx, VkQueueFamilyProperties_size
    jmp .next_family
.found:
    mov [rbx + VulkanGpu.physical_device], r13
    mov [rbx + VulkanGpu.queue_family], ecx
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.vendorID]
    mov [rbx + VulkanGpu.vendor_id], eax
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.deviceID]
    mov [rbx + VulkanGpu.device_id], eax
    mov eax, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.apiVersion]
    mov [rbx + VulkanGpu.api_version], eax
    lea rsi, [rsp + DeviceEnumeration.properties + VkPhysicalDeviceProperties.deviceName]
    lea rdi, [rbx + VulkanGpu.device_name]
    mov ecx, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
    rep movsb
    add rbx, VulkanGpu_size
    inc r14d
    jmp .next_device
.done:
    mov edx, r14d
    xor eax, eax
.return:
    add rsp, DeviceEnumeration_size + 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = contexto, rsi = buffer zerado, rdx = bytes, ecx = uso Vulkan,
; r8d = flags de memória preferidas, ou zero para o primeiro tipo compatível.
; eax = VkResult. O buffer tem alocação própria e mapa persistente integral.
; Os recursos adquiridos ficam no descritor para limpeza pelo chamador.
vkt_create_buffer:
    mov r9d, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
    jmp create_buffer

; Mesma ABI, com memória local do dispositivo e sem mapa no host.
vkt_create_local_buffer:
    xor r8d, r8d
    mov r9d, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
create_buffer:
    push rbx
    push r12
    push r13
    sub rsp, BufferCreation_size
    mov rbx, rdi
    mov r12, rsi
    mov r13d, ecx
    mov [rsp + BufferCreation.preferred], r8d
    mov [rsp + BufferCreation.required], r9d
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

    lea rdi, [rsp + BufferCreation.memory_properties]
    mov esi, [rsp + BufferCreation.requirements + VkMemoryRequirements.memoryTypeBits]
    mov edx, [rsp + BufferCreation.preferred]
    mov ecx, [rsp + BufferCreation.required]
    call select_memory
    test eax, eax
    js .missing
    mov r13d, eax
    mov [rsp + BufferCreation.fallback], edx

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
    jnz .allocation_error
    mov rax, [rsp + BufferCreation.result]
    mov [r12 + VulkanTransferBuffer.memory], rax

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [r12 + VulkanTransferBuffer.handle]
    mov rdx, [r12 + VulkanTransferBuffer.memory]
    xor ecx, ecx
    call vkBindBufferMemory wrt ..plt
    test eax, eax
    jnz .return
    cmp dword [rsp + BufferCreation.required], VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
    jne .return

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
.allocation_error:
    ; Se o heap preferido estiver cheio, tenta o tipo original uma vez.
    cmp eax, VK_ERROR_OUT_OF_DEVICE_MEMORY
    jne .return
    mov ecx, [rsp + BufferCreation.fallback]
    cmp r13d, ecx
    je .return
    mov r13d, ecx
    jmp .allocate
.missing:
    mov eax, VK_ERROR_FEATURE_NOT_PRESENT
.return:
    add rsp, BufferCreation_size
    pop r13
    pop r12
    pop rbx
    ret

; rdi = propriedades do dispositivo, esi = memoryTypeBits do buffer,
; edx = flags preferidas. eax = tipo selecionado, edx = primeiro compatível.
; Retorna -1 em ambos se nenhum tipo visível ao host atender ao buffer.
vkt_select_host_memory:
    mov ecx, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT
; ECX contém as propriedades obrigatórias. O restante da ABI é o mesmo.
select_memory:
    mov r8d, edx
    mov r10d, ecx
    mov edx, -1
    mov r9d, [rdi + VkPhysicalDeviceMemoryProperties.memoryTypeCount]
    cmp r9d, VK_MAX_MEMORY_TYPES
    ja .fallback
    xor ecx, ecx
.type:
    cmp ecx, r9d
    jae .fallback
    bt esi, ecx
    jnc .next
    mov eax, [rdi + rcx * VkMemoryType_size + VkPhysicalDeviceMemoryProperties.memoryTypes + VkMemoryType.propertyFlags]
    ; Buffers comuns com um dispositivo Vulkan 1.0 usam as propriedades básicas.
    test eax, ~(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT)
    jnz .next
    mov r11d, eax
    and r11d, r10d
    cmp r11d, r10d
    jne .next
    cmp edx, -1
    cmove edx, ecx
    and eax, r8d
    cmp eax, r8d
    je .preferred
.next:
    inc ecx
    jmp .type
.preferred:
    mov eax, ecx
    ret
.fallback:
    mov eax, edx
    ret
