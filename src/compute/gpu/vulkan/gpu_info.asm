bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vkt_create_instance, vkt_list_devices, vkDestroyInstance
extern vkCreateInstance, vkGetInstanceProcAddr, vkGetPhysicalDeviceMemoryProperties
extern vkEnumerateDeviceExtensionProperties
extern cli_write_stdout
global gpu_info_cli:function

struc GpuInfoFrame
 .devices: resb VKT_MAX_DEVICES * VulkanGpu_size
 .instance: resq 1
 .properties2: resq 1
 .memory: resb VkPhysicalDeviceMemoryProperties_size
 .pci: resb VkPhysicalDevicePCIBusInfoPropertiesEXT_size
 .line: resb VK_MAX_PHYSICAL_DEVICE_NAME_SIZE + 32
endstruc
GPU_INFO_FRAME_SIZE equ (GpuInfoFrame_size + 15) & -16
INSTANCE_CREATE_OFFSET equ VkApplicationInfo_size
INVENTORY_INSTANCE_FRAME_SIZE equ VkApplicationInfo_size + VkInstanceCreateInfo_size + 16

section .rodata
usage: db "ramvex-vulkan gpu-info [--details]", 10
usage_len equ $ - usage
details_option: db "--details", 0
details_option_len equ $ - details_option
failure: db "Falha ao listar GPUs Vulkan.", 10
failure_len equ $ - failure
instance_version_name: db "vkEnumerateInstanceVersion", 0
properties2_name: db "vkGetPhysicalDeviceProperties2", 0
pci_extension: db "VK_EXT_pci_bus_info", 0
pci_extension_len equ $ - pci_extension
missing_pci: db "indisponivel"
missing_pci_len equ $ - missing_pci
digits_hex: db "0123456789abcdef"

section .text

; RDI = argv após gpu-info, RSI = quantidade. Retorna status de processo.
; A instância é exclusiva. A variante detalhada acrescenta PCI e heaps.
gpu_info_cli:
    xor r8d, r8d
    test rsi, rsi
    jz .start
    cmp rsi, 1
    jne .usage
    mov rsi, [rdi]
    lea rdi, [details_option]
    mov ecx, details_option_len
    repe cmpsb
    jne .usage
    mov r8d, 1
.start:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, GPU_INFO_FRAME_SIZE
    mov r14d, r8d
    lea rdi, [rsp + GpuInfoFrame.instance]
    test r14d, r14d
    jnz .extended_instance
    call vkt_create_instance
    jmp .enumerate
.extended_instance:
    call create_inventory_instance
    mov [rsp + GpuInfoFrame.properties2], rdx
.enumerate:
    test eax, eax
    jnz .failure
    lea rbx, [rsp + GpuInfoFrame.devices]
    mov rdi, [rsp + GpuInfoFrame.instance]
    mov esi, VK_QUEUE_COMPUTE_BIT
    mov rdx, rbx
    call vkt_list_devices
    test eax, eax
    jnz .close
    mov r13d, edx
    xor r12d, r12d
.next:
    cmp r12d, r13d
    je .done
    test r14d, r14d
    jz .line
    mov rdi, rbx
    mov rsi, [rsp + GpuInfoFrame.properties2]
    lea rdx, [rsp + GpuInfoFrame.pci]
    call query_pci
    mov r15d, eax
.line:
    lea rdi, [rsp + GpuInfoFrame.line]
    test r14d, r14d
    jz .device_index
    mov dword [rdi], 'gpu' | (9 << 24)
    add rdi, 4
.device_index:
    mov eax, r12d
    call append_decimal
    mov al, 9
    stosb
    lea rsi, [rbx + VulkanGpu.device_name]
    mov ecx, VK_MAX_PHYSICAL_DEVICE_NAME_SIZE
.name:
    lodsb
    test al, al
    jz .append_details
    test r14d, r14d
    jz .name_byte
    cmp al, 32
    jae .name_byte
    mov al, ' '
.name_byte:
    stosb
    dec ecx
    jnz .name
.append_details:
    test r14d, r14d
    jz .device_line
    mov al, 9
    stosb
    test r15d, r15d
    jnz .pci_address
    lea rsi, [missing_pci]
    mov ecx, missing_pci_len
    rep movsb
    jmp .device_line
.pci_address:
    lea rsi, [rsp + GpuInfoFrame.pci]
    call append_pci_address
.device_line:
    lea rsi, [rsp + GpuInfoFrame.line]
    call write_line
    test rax, rax
    jnz .close
    test r14d, r14d
    jz .advance
    mov rdi, [rbx + VulkanGpu.physical_device]
    lea rsi, [rsp + GpuInfoFrame.memory]
    call vkGetPhysicalDeviceMemoryProperties wrt ..plt
    xor r15d, r15d
    cmp dword [rsp + GpuInfoFrame.memory + VkPhysicalDeviceMemoryProperties.memoryHeapCount], VK_MAX_MEMORY_HEAPS
    ja .bad_heaps
.heap:
    cmp r15d, [rsp + GpuInfoFrame.memory + VkPhysicalDeviceMemoryProperties.memoryHeapCount]
    jae .advance
    lea rdi, [rsp + GpuInfoFrame.line]
    mov eax, 'heap'
    stosd
    mov al, 9
    stosb
    mov eax, r12d
    call append_decimal
    mov al, 9
    stosb
    mov eax, r15d
    call append_decimal
    mov al, 9
    stosb
    imul rax, r15, VkMemoryHeap_size
    mov rax, [rsp + GpuInfoFrame.memory + VkPhysicalDeviceMemoryProperties.memoryHeaps + rax]
    call append_decimal
    mov al, 9
    stosb
    mov ax, '0x'
    stosw
    imul rax, r15, VkMemoryHeap_size
    mov eax, [rsp + GpuInfoFrame.memory + VkPhysicalDeviceMemoryProperties.memoryHeaps + rax + VkMemoryHeap.flags]
    mov ecx, 8
    call append_hex
    lea rsi, [rsp + GpuInfoFrame.line]
    call write_line
    test rax, rax
    jnz .close
    inc r15d
    jmp .heap
.advance:
    inc r12d
    add rbx, VulkanGpu_size
    jmp .next
.bad_heaps:
    mov eax, -EINVAL
    jmp .close
.done:
    xor eax, eax
.close:
    mov ebx, eax
    mov rdi, [rsp + GpuInfoFrame.instance]
    xor esi, esi
    call vkDestroyInstance wrt ..plt
    xor eax, eax
    test ebx, ebx
    jz .return
.failure:
    lea rsi, [failure]
    mov edx, failure_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 1
.return:
    add rsp, GPU_INFO_FRAME_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.usage:
    lea rsi, [usage]
    mov edx, usage_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 2
    ret

; RDI = saída da instância. EAX = VkResult, RDX = consulta 1.1 opcional.
create_inventory_instance:
    push rbx
    sub rsp, INVENTORY_INSTANCE_FRAME_SIZE
    mov rbx, rdi
    xor edi, edi
    lea rsi, [instance_version_name]
    call vkGetInstanceProcAddr wrt ..plt
    test rax, rax
    jz .version_1_0
    mov rdi, rsp
    call rax
    test eax, eax
    jnz .version_1_0
    cmp dword [rsp], VK_API_VERSION_1_1
    jb .version_1_0
    vkt_init_info rsp, VkApplicationInfo, VK_STRUCTURE_TYPE_APPLICATION_INFO
    mov dword [rsp + VkApplicationInfo.apiVersion], VK_API_VERSION_1_1
    vkt_init_info rsp + INSTANCE_CREATE_OFFSET, VkInstanceCreateInfo, VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
    lea rdi, [rsp + INSTANCE_CREATE_OFFSET]
    mov [rdi + VkInstanceCreateInfo.pApplicationInfo], rsp
    xor esi, esi
    mov rdx, rbx
    call vkCreateInstance wrt ..plt
    cmp eax, VK_ERROR_INCOMPATIBLE_DRIVER
    je .version_1_0
    test eax, eax
    jnz .return
    mov rdi, [rbx]
    lea rsi, [properties2_name]
    call vkGetInstanceProcAddr wrt ..plt
    mov rdx, rax
    xor eax, eax
    jmp .return
.version_1_0:
    mov rdi, rbx
    call vkt_create_instance
    xor edx, edx
.return:
    add rsp, INVENTORY_INSTANCE_FRAME_SIZE
    pop rbx
    ret

; RDI = VulkanGpu, RSI = vkGetPhysicalDeviceProperties2, RDX = destino PCI.
; EAX = 1 quando os campos foram consultados, zero quando indisponíveis.
query_pci:
    xor eax, eax
    test rsi, rsi
    jz .done
    cmp dword [rdi + VulkanGpu.api_version], VK_API_VERSION_1_1
    jb .done
    push rbx
    push r12
    push r13
    sub rsp, VkPhysicalDeviceProperties2_size + 8
    mov rbx, [rdi + VulkanGpu.physical_device]
    mov r12, rsi
    mov r13, rdx
    mov rdi, rbx
    call has_pci_extension
    test eax, eax
    jz .restore
    vkt_init_info r13, VkPhysicalDevicePCIBusInfoPropertiesEXT, VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PCI_BUS_INFO_PROPERTIES_EXT
    vkt_init_info rsp, VkPhysicalDeviceProperties2, VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2
    mov [rsp + VkPhysicalDeviceProperties2.pNext], r13
    mov rdi, rbx
    mov rsi, rsp
    call r12
    xor eax, eax
    cmp dword [r13 + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciBus], 0xff
    ja .restore
    cmp dword [r13 + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciDevice], 0x1f
    ja .restore
    cmp dword [r13 + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciFunction], 7
    ja .restore
    mov eax, 1
.restore:
    add rsp, VkPhysicalDeviceProperties2_size + 8
    pop r13
    pop r12
    pop rbx
.done:
    ret

; RDI = VkPhysicalDevice. EAX = 1 se a extensão foi enumerada.
has_pci_extension:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 24
    mov rbx, rdi
    xor esi, esi
    lea rdx, [rsp]
    xor ecx, ecx
    call vkEnumerateDeviceExtensionProperties wrt ..plt
    test eax, eax
    jnz .missing
    mov r12d, [rsp]
    test r12d, r12d
    jz .missing
    imul r13, r12, VkExtensionProperties_size
    xor edi, edi
    mov rsi, r13
    mov edx, PROT_READ | PROT_WRITE
    mov r10d, MAP_PRIVATE | MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    mov eax, SYS_mmap
    syscall
    test rax, rax
    js .missing
    mov r14, rax
    mov rdi, rbx
    xor esi, esi
    lea rdx, [rsp]
    mov rcx, r14
    call vkEnumerateDeviceExtensionProperties wrt ..plt
    xor ebx, ebx
    cmp eax, VK_INCOMPLETE
    je .scan
    test eax, eax
    jnz .unmap
.scan:
    cmp dword [rsp], r12d
    ja .unmap
    mov r8d, [rsp]
    mov r9, r14
.extension:
    test r8d, r8d
    jz .unmap
    mov rdi, r9
    lea rsi, [pci_extension]
    mov ecx, pci_extension_len
    repe cmpsb
    je .found
    add r9, VkExtensionProperties_size
    dec r8d
    jmp .extension
.found:
    mov ebx, 1
.unmap:
    mov rdi, r14
    mov rsi, r13
    mov eax, SYS_munmap
    syscall
    mov eax, ebx
    jmp .release
.missing:
    xor eax, eax
.release:
    add rsp, 24
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; RSI = campos PCI. RDI avança sobre o endereço formatado.
append_pci_address:
    sub rsp, 8
    mov eax, [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciDomain]
    mov ecx, 4
    cmp eax, 0xffff
    jbe .domain
    mov ecx, 8
.domain:
    call append_hex
    mov al, ':'
    stosb
    mov eax, [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciBus]
    mov ecx, 2
    call append_hex
    mov al, ':'
    stosb
    mov eax, [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciDevice]
    mov ecx, 2
    call append_hex
    mov al, '.'
    stosb
    mov eax, [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciFunction]
    mov ecx, 1
    call append_hex
    add rsp, 8
    ret

; RAX = uint64_t. RDI avança sobre os dígitos.
append_decimal:
    sub rsp, 24
    lea r8, [rsp + 24]
    mov ecx, 10
.digit:
    xor edx, edx
    div rcx
    dec r8
    add dl, '0'
    mov [r8], dl
    test rax, rax
    jnz .digit
    lea rcx, [rsp + 24]
    sub rcx, r8
    mov rsi, r8
    rep movsb
    add rsp, 24
    ret

; EAX = valor, ECX = número de nibbles. Preserva RSI.
append_hex:
    mov r9d, eax
    lea r8, [digits_hex]
    lea ecx, [rcx * 4 - 4]
.digit:
    mov edx, r9d
    shr edx, cl
    and edx, 15
    mov al, [r8 + rdx]
    stosb
    sub ecx, 4
    jns .digit
    ret

; RSI = início, RDI = fim. Acrescenta quebra de linha e propaga -errno.
write_line:
    mov al, 10
    stosb
    mov rdx, rdi
    sub rdx, rsi
    jmp cli_write_stdout
