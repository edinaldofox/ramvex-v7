%include "vulkan_matvec.inc"

; Projeção residente emprestada à sessão. O primeiro campo recebe
; rdi = projeção, rsi = destino FP32, rdx = ativação FP32.
struc Qwen3VulkanProjection
 .project: resq 1
 .error: resq 1
 .completed: resq 1
 .output_bytes: resq 1
 .matrix: resb VulkanMatvec_size
endstruc

struc Qwen3Vulkan
 .output: resb Qwen3VulkanProjection_size
 .gate: resb Qwen3VulkanProjection_size
 .up: resb Qwen3VulkanProjection_size
 .down: resb Qwen3VulkanProjection_size
 .attn_out: resb Qwen3VulkanProjection_size
 .paired_gate_up: resq 1
 .attention_weight: resq 1
 .device_index: resq 1
 .skip_bf16: resq 1
 .device: resb VulkanMatvecDevice_size
endstruc
