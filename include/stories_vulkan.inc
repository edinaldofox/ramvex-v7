%include "vulkan_matvec.inc"

; A sessão toma emprestado o descritor no início da estrutura.
struc StoriesVulkan
 .projection: resb StoriesOutputProjection_size
 .error: resq 1
 .completed: resq 1
 .matrix_source: resq 1
 .uploads: resq 1
 .submissions: resq 1
 .pad: resq 1
 .matvec: resb VulkanMatvec_size
endstruc
