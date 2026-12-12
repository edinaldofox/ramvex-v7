%ifndef RAMVEX_VULKAN_MATVEC
%define RAMVEX_VULKAN_MATVEC

%include "vulkan_transfer.inc"

VKM_LOCAL_SHIFT equ 6
VKM_LOCAL_SIZE equ 1 << VKM_LOCAL_SHIFT
VKM_QUANT_LOCAL_SIZE equ 32
VKM_SHAPE_SIZE equ 8
VKM_MAX_BATCH equ 8
VKM_FORMAT_COUNT equ 8

struc MatvecFormat
 .dtype: resd 1
 .local_size: resd 1
 .block_shift: resd 1
 .block_bytes: resd 1
 .half_offset: resd 1
 .half_count: resd 1
 .push_bytes: resd 1
 .cache_set: resd 1 ; segundo conjunto, quando o programa usa cache K/V
 .code_size: resq 1
 .code: resq 1
 .entry: resq 1
endstruc

struc VulkanMatvecProgram
 .set_layout: resq 1
 .cache_layout: resq 1
 .pipeline_layout: resq 1
 .pipeline: resq 1
endstruc

; Dispositivo de posse exclusiva, com um programa imutável por formato.
struc VulkanMatvecDevice
 .transfer: resb VulkanTransfer_size
 .programs: resb VKM_FORMAT_COUNT * VulkanMatvecProgram_size
endstruc

; Contexto de posse exclusiva, zerado pelo chamador.
struc VulkanMatvec
 .transfer: resb VulkanTransfer_size
 .program: resb VulkanMatvecProgram_size
 .descriptor_pool: resq 1
 .descriptor_set: resq 1
 .max_groups: resd 1
 .max_groups_y: resd 1
 .atom_mask: resq 1
 .bound_rows: resd 1
 .bound_cols: resd 1
 .max_groups_z: resd 1
 .recorded_positions: resd 1 ; posições da gravação reutilizável do vínculo atual
 .format: resq 1
 .shared_program: resq 1 ; entrada emprestada de VulkanMatvecDevice.programs, ou zero
 .storage_range: resd 1
 .allocation_limit: resd 1
endstruc

%endif
