bits 64
default rel

%include "linux.inc"
%include "vulkan_abi.inc"

global vkCreateInstance, vkDestroyInstance, vkEnumeratePhysicalDevices
global vkGetPhysicalDeviceProperties, vkGetPhysicalDeviceQueueFamilyProperties, vkCreateDevice
global vkGetInstanceProcAddr, vkEnumerateDeviceExtensionProperties, vkGetPhysicalDeviceMemoryProperties

section .rodata
selected: db "GPU simulada 1 selecionada", 10
selected_len equ $ - selected
pci_extension: db "VK_EXT_pci_bus_info", 0
pci_extension_len equ $ - pci_extension

section .text

vkCreateInstance:
%ifdef MOCK_NO_INSTANCE
    mov eax, SYS_exit
    mov edi, 76
    syscall
%else
    mov qword [rdx], 16
    xor eax, eax
    ret
%endif

vkDestroyInstance:
    ret

vkEnumeratePhysicalDevices:
    mov dword [rsi], 4
    mov qword [rdx], 1
    mov qword [rdx + 8], 2
    mov qword [rdx + 16], 3
    mov qword [rdx + 24], 4
    xor eax, eax
    ret

vkGetPhysicalDeviceProperties:
    mov dword [rsi + VkPhysicalDeviceProperties.apiVersion], VK_API_VERSION_1_1
    mov ecx, VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
    mov eax, VK_PHYSICAL_DEVICE_TYPE_CPU
    cmp edi, 1
    cmove ecx, eax
    mov [rsi + VkPhysicalDeviceProperties.deviceType], ecx
    mov dword [rsi + VkPhysicalDeviceProperties.vendorID], 1
    mov [rsi + VkPhysicalDeviceProperties.deviceID], edi
    mov dword [rsi + VkPhysicalDeviceProperties.deviceName], "GPU "
    lea eax, [rdi + '0']
    mov [rsi + VkPhysicalDeviceProperties.deviceName + 4], ax
    ret

vkGetPhysicalDeviceQueueFamilyProperties:
    mov dword [rsi], 1
    mov dword [rdx + VkQueueFamilyProperties.queueCount], 1
%ifdef MOCK_NO_COMPUTE_GPU
    mov dword [rdx + VkQueueFamilyProperties.queueFlags], VK_QUEUE_GRAPHICS_BIT
%else
    mov dword [rdx + VkQueueFamilyProperties.queueFlags], VK_QUEUE_COMPUTE_BIT
    cmp edi, 3
    jb .done
    mov dword [rdx + VkQueueFamilyProperties.queueFlags], VK_QUEUE_GRAPHICS_BIT
    cmp edi, 4
    jne .done
    mov dword [rsi], 2
    mov dword [rdx + VkQueueFamilyProperties_size + VkQueueFamilyProperties.queueCount], 1
    mov dword [rdx + VkQueueFamilyProperties_size + VkQueueFamilyProperties.queueFlags], VK_QUEUE_COMPUTE_BIT
.done:
%endif
    ret

; Fornece a consulta 1.1 somente no cenário que a anuncia.
vkGetInstanceProcAddr:
    xor eax, eax
%ifndef MOCK_VULKAN_1_0
    cmp byte [rsi + 2], 'E'
    lea rax, [instance_version]
    lea rdx, [device_properties2]
    cmovne rax, rdx
%endif
    ret

instance_version:
    mov dword [rdi], VK_API_VERSION_1_1
    xor eax, eax
    ret

vkEnumerateDeviceExtensionProperties:
    mov dword [rdx], 2
    xor eax, eax
    test rcx, rcx
    jz .done
    ; A segunda GPU nunca disponibiliza a extensão PCI.
    cmp edi, 2
    jne .unknown_extensions
    lea rdi, [rcx + VkExtensionProperties_size]
    lea rsi, [pci_extension]
    mov ecx, pci_extension_len
    rep movsb
    mov eax, VK_INCOMPLETE
.done:
    ret
.unknown_extensions:
    mov byte [rcx], 0
    mov byte [rcx + VkExtensionProperties_size], 0
    ret

device_properties2:
    cmp edi, 2
    jne .unexpected
    cmp dword [rsi], VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2
    jne .unexpected
    mov rsi, [rsi + VkPhysicalDeviceProperties2.pNext]
    cmp dword [rsi], VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PCI_BUS_INFO_PROPERTIES_EXT
    jne .unexpected
    mov dword [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciDomain], 0xabcd
    mov dword [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciBus], 0x1a
    mov dword [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciDevice], 0x0b
    mov dword [rsi + VkPhysicalDevicePCIBusInfoPropertiesEXT.pciFunction], 3
    ret
.unexpected:
    mov eax, SYS_exit
    mov edi, 76
    syscall

vkGetPhysicalDeviceMemoryProperties:
    lea rdx, [rsi + VkPhysicalDeviceMemoryProperties.memoryHeaps]
    mov dword [rsi + VkPhysicalDeviceMemoryProperties.memoryHeapCount], 1
    mov eax, edi
    shl rax, 32
    mov [rdx], rax
    mov dword [rdx + VkMemoryHeap.flags], 1
    ret

; Confirma a seleção do segundo dispositivo elegível e sua fila compute.
; Falha antes da criação, pois os handles de teste pertencem à simulação.
vkCreateDevice:
    cmp rdi, 4
    jne .fail
    mov rax, [rsi + VkDeviceCreateInfo.pQueueCreateInfos]
    cmp dword [rax + VkDeviceQueueCreateInfo.queueFamilyIndex], 1
    jne .fail
    mov edi, 2
    lea rsi, [selected]
    mov edx, selected_len
    mov eax, SYS_write
    syscall
.fail:
    mov eax, VK_ERROR_INITIALIZATION_FAILED
    ret
