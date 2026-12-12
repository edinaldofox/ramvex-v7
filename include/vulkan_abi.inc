; Tamanhos, offsets e constantes conferidos com vulkan_core.h em Linux x86-64.
; Os layouts correspondem à ABI SysV AMD64.

VkInstanceCreateInfo_size equ 64

VkPhysicalDeviceProperties_size equ 824
VkPhysicalDeviceProperties.deviceType equ 16
VkPhysicalDeviceProperties.vendorID equ 8
VkPhysicalDeviceProperties.deviceID equ 12
VkPhysicalDeviceProperties.deviceName equ 20

VkQueueFamilyProperties_size equ 24
VkQueueFamilyProperties.queueFlags equ 0
VkQueueFamilyProperties.queueCount equ 4

VkPhysicalDeviceMemoryProperties_size equ 520
VkPhysicalDeviceMemoryProperties.memoryTypeCount equ 0
VkPhysicalDeviceMemoryProperties.memoryTypes equ 4

VkMemoryType_size equ 8
VkMemoryType.propertyFlags equ 0

VkDeviceQueueCreateInfo_size equ 40
VkDeviceQueueCreateInfo.queueFamilyIndex equ 20
VkDeviceQueueCreateInfo.queueCount equ 24
VkDeviceQueueCreateInfo.pQueuePriorities equ 32

VkDeviceCreateInfo_size equ 72
VkDeviceCreateInfo.queueCreateInfoCount equ 20
VkDeviceCreateInfo.pQueueCreateInfos equ 24

VkBufferCreateInfo_size equ 56
VkBufferCreateInfo.size equ 24
VkBufferCreateInfo.usage equ 32

VkMemoryRequirements_size equ 24
VkMemoryRequirements.size equ 0
VkMemoryRequirements.memoryTypeBits equ 16

VkMemoryAllocateInfo_size equ 32
VkMemoryAllocateInfo.allocationSize equ 16
VkMemoryAllocateInfo.memoryTypeIndex equ 24

VkCommandPoolCreateInfo_size equ 24
VkCommandPoolCreateInfo.queueFamilyIndex equ 20

VkCommandBufferAllocateInfo_size equ 32
VkCommandBufferAllocateInfo.commandPool equ 16
VkCommandBufferAllocateInfo.commandBufferCount equ 28

VkFenceCreateInfo_size equ 24

VkMappedMemoryRange_size equ 40
VkMappedMemoryRange.memory equ 16
VkMappedMemoryRange.offset equ 24
VkMappedMemoryRange.size equ 32

VkCommandBufferBeginInfo_size equ 32
VkCommandBufferBeginInfo.flags equ 16

VkBufferCopy_size equ 24
VkBufferCopy.srcOffset equ 0
VkBufferCopy.dstOffset equ 8
VkBufferCopy.size equ 16

VkMemoryBarrier_size equ 24
VkMemoryBarrier.srcAccessMask equ 16
VkMemoryBarrier.dstAccessMask equ 20

VkSubmitInfo_size equ 72
VkSubmitInfo.commandBufferCount equ 40
VkSubmitInfo.pCommandBuffers equ 48

VK_SUCCESS equ 0
VK_INCOMPLETE equ 5
VK_TIMEOUT equ 2
VK_ERROR_OUT_OF_DEVICE_MEMORY equ -2
VK_ERROR_DEVICE_LOST equ -4
VK_ERROR_FEATURE_NOT_PRESENT equ -8
VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO equ 1
VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO equ 2
VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO equ 3
VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO equ 12
VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO equ 5
VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO equ 39
VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO equ 40
VK_STRUCTURE_TYPE_FENCE_CREATE_INFO equ 8
VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE equ 6
VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO equ 42
VK_STRUCTURE_TYPE_MEMORY_BARRIER equ 46
VK_STRUCTURE_TYPE_SUBMIT_INFO equ 4
VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU equ 1
VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU equ 2
VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU equ 3
VK_QUEUE_TRANSFER_BIT equ 4
VK_QUEUE_GRAPHICS_BIT equ 1
VK_QUEUE_COMPUTE_BIT equ 2
VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT equ 2
VK_BUFFER_USAGE_TRANSFER_SRC_BIT equ 1
VK_BUFFER_USAGE_TRANSFER_DST_BIT equ 2
VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT equ 1
VK_PIPELINE_STAGE_TRANSFER_BIT equ 4096
VK_PIPELINE_STAGE_HOST_BIT equ 16384
VK_ACCESS_TRANSFER_WRITE_BIT equ 4096
VK_ACCESS_HOST_READ_BIT equ 8192
VK_MAX_PHYSICAL_DEVICE_NAME_SIZE equ 256
VK_HEADER_VERSION equ 275

VK_WHOLE_SIZE equ -1
