bits 64
default rel
%include "linux.inc"
%include "qwen3.inc"

extern qwen3_model_map_fd, qwen3_model_unmap
extern qwen3_decode_init, qwen3_decode_step, qwen3_decode_destroy, kv_cache_get
extern qwen3_decode_enable_avx2, qwen3_decode_prefill_pair
global _start

%ifdef RAMVEX_WITH_VULKAN
%include "qwen3_vulkan.inc"
%include "qwen3_gpu.inc"
extern qwen3_vulkan_enable, qwen3_vulkan_destroy
extern qwen3_vulkan_enable_attention
extern qwen3_gpu_init, qwen3_gpu_step, qwen3_gpu_destroy
extern qwen3_gpu_cache_location, vkt_invalidate_buffer
extern kv_cache_checkpoint, kv_cache_rollback
%else
extern qwen3_decode_enable_threads
%endif

section .rodata
prefix: dq 5, 7, 11, 13, 17
mxcsr_test: dd 0x5f80
%ifdef RAMVEX_WITH_VULKAN
projection_modes: db "lguda"
projection_modes_count equ $ - projection_modes
%else
avx2_mode: db "avx2", 0
avx2_mode_len equ $ - avx2_mode
pair_mode: db "pair", 0
pair_mode_len equ $ - pair_mode
avx2_pair_mode: db "avx2-pair", 0
avx2_pair_mode_len equ $ - avx2_pair_mode
kv_mode: db "kv-only", 0
kv_mode_len equ $ - kv_mode
%endif

%macro evaluate_position 0
    lea rdi, [session]
    mov rsi, [r13 + r14 * 8]
%ifndef RAMVEX_WITH_VULKAN
    lea rcx, [next_id]
    test ebp, 4
    jz %%output_ready
    cmp r14d, 3
    jae %%output_ready
    xor ecx, ecx
%%output_ready:
    test ebp, 2
    jz %%single
    test r14d, r14d
    jz %%single
    mov rdx, [r13 + r14 * 8 + 8]
    call qwen3_decode_prefill_pair
    jmp %%done
%%single:
    mov rdx, rcx
%else
    cmp dword [gpu_positions], 3
    jne %%gpu_single
    test r14d, r14d
    jz %%gpu_single
    mov rdx, [r13 + r14 * 8 + 8]
    lea rcx, [next_id]
    call qwen3_decode_prefill_pair
    jmp %%done
%%gpu_single:
    lea rdx, [next_id]
%endif
    call qwen3_decode_step
%%done:
%endmacro

%ifdef RAMVEX_WITH_VULKAN
section .data
gpu_positions: dd 5 ; "p" calcula logits nas posições 0, 2 e 4.
gpu_full_positions: dd 5 ; "z" percorre três faixas com o limite de teste.
%endif

section .bss
align 16
model: resb Qwen3Model_size
session: resb Qwen3Session_size
entry: resb KvEntry_size
next_id: resq 1
mxcsr_after: resd 1
%ifdef RAMVEX_WITH_VULKAN
alignb 8
vulkan: resb Qwen3Vulkan_size
gpu: resb Qwen3Gpu_size
gpu_decode_only: resb 1
gpu_full: resb 1
%endif

section .text
_start:
%ifdef RAMVEX_WITH_VULKAN
    mov rbp, -1
    cmp qword [rsp], 3
    jne .single_argument
    mov rsi, [rsp + 24]
    mov al, [rsi]
    cmp al, 'x'
    je .only_gpu
    cmp al, 'w'
    je .local_gpu_weights
    cmp al, 'z'
    je .gpu_long
    cmp al, 'v'
    je .late_gpu
    cmp al, 'p'
    jne .projection
    mov dword [gpu_positions], 3
    mov al, [rsi + 1]
    test al, al
    jz .open
.projection:
    lea rdi, [projection_modes]
    mov ecx, projection_modes_count
    repne scasb
    jne .fail
    mov eax, projection_modes_count - 1
    sub eax, ecx
    imul ebp, eax, Qwen3VulkanProjection_size
    jmp .open
.late_gpu:
    cmp byte [rsi + 1], 0
    jne .fail
    mov byte [gpu_decode_only], 1
    jmp .open
.gpu_long:
    mov dword [gpu_full_positions], 65
.only_gpu:
    cmp byte [rsi + 1], 0
    jne .fail
    mov byte [gpu_full], 1
    jmp .open
.local_gpu_weights:
    cmp byte [rsi + 1], 0
    jne .fail
    mov byte [gpu_full], 2
    jmp .open
.single_argument:
%else
    xor ebp, ebp
    mov rax, [rsp]
    cmp rax, 3
    jb .single_argument
    cmp rax, 4
    ja .fail
    mov rsi, [rsp + 24]
    lea rdi, [avx2_mode]
    mov ecx, avx2_mode_len
    repe cmpsb
    jne .check_pair
    mov ebp, 1
    jmp .open
.check_pair:
    mov rsi, [rsp + 24]
    lea rdi, [pair_mode]
    mov ecx, pair_mode_len
    repe cmpsb
    jne .check_avx2_pair
    mov ebp, 2
    jmp .open
.check_avx2_pair:
    mov rsi, [rsp + 24]
    lea rdi, [avx2_pair_mode]
    mov ecx, avx2_pair_mode_len
    repe cmpsb
    jne .check_kv
    mov ebp, 3
    jmp .open
.check_kv:
    mov rsi, [rsp + 24]
    lea rdi, [kv_mode]
    mov ecx, kv_mode_len
    repe cmpsb
    jne .fail
    mov ebp, 6
    jmp .open
.single_argument:
%endif
    cmp qword [rsp], 2
    jne .fail
.open:
    mov rsi, [rsp + 16]
    mov edi, AT_FDCWD
    mov edx, O_CLOEXEC
    xor r10d, r10d
    mov eax, SYS_openat
    syscall
    test rax, rax
    js .fail
    mov r12d, eax
    lea rdi, [model]
    mov esi, eax
    call qwen3_model_map_fd
    test rax, rax
    jnz .fail
    mov edi, r12d
    mov eax, SYS_close
    syscall
%ifdef RAMVEX_WITH_VULKAN
    cmp byte [gpu_full], 0
    jne .run_full_gpu
%endif
    lea rdi, [session]
    lea rsi, [model]
    mov edx, 6
    call qwen3_decode_init
    test rax, rax
    jnz .fail
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [session]
    call qwen3_decode_enable_avx2
    cmp rax, -ENOTSUP
    je .enable_gpu
    test rax, rax
    jnz .fail
.enable_gpu:
    cmp byte [gpu_decode_only], 0
    jne .ready_gpu
    lea rdi, [vulkan]
    lea rsi, [session]
    xor edx, edx
    call qwen3_vulkan_enable
    test rax, rax
    jnz .fail
    lea rdi, [vulkan]
    lea rsi, [session]
    call qwen3_vulkan_enable_attention
    cmp rax, -ENOTSUP
    je .ready_gpu
    test rax, rax
    jnz .fail
.ready_gpu:
%else
    cmp qword [rsp], 4
    jne .select_avx2
    mov rax, [rsp + 32]
    cmp byte [rax + 1], 0
    jne .fail
    movzx esi, byte [rax]
    sub esi, '0'
    cmp esi, 9
    ja .fail
    lea rdi, [session]
    call qwen3_decode_enable_threads
    test rax, rax
    jnz .fail
.select_avx2:
    test ebp, 1
    jz .ready
    lea rdi, [session]
    call qwen3_decode_enable_avx2
    cmp rax, -ENOTSUP
    je .skip
    test rax, rax
    jnz .fail
.ready:
%endif

    lea r13, [prefix]
    xor r14d, r14d
    ldmxcsr [mxcsr_test]
    lea rdi, [session]
    mov rsi, [model + Qwen3Model.vocab]
    lea rdx, [next_id]
    call qwen3_decode_step
    cmp rax, -EINVAL
    jne .fail
%ifndef RAMVEX_WITH_VULKAN
    lea rdi, [session]
    mov rsi, [prefix]
    mov rdx, [model + Qwen3Model.vocab]
    lea rcx, [next_id]
    call qwen3_decode_prefill_pair
    cmp rax, -EINVAL
    jne .fail
%endif
.token:
    cmp r14d, 1
    jne .evaluate

    ; Força falha de scratch após guardar o primeiro token do prefixo.
    mov r15, [session + Qwen3Session.arena + Arena.capacity]
    mov rax, [session + Qwen3Session.arena + Arena.cursor]
    mov [session + Qwen3Session.arena + Arena.capacity], rax
    mov qword [next_id], -1
    evaluate_position
    cmp rax, -ENOSPC
    jne .fail
    cmp qword [next_id], -1
    jne .fail
    cmp qword [session + Qwen3Session.cache + KvCache.token_count], 1
    jne .fail
    cmp qword [session + Qwen3Session.cache + KvCache.pending_count], 0
    jne .fail
    cmp qword [session + Qwen3Session.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .fail
    mov [session + Qwen3Session.arena + Arena.capacity], r15
.evaluate:
    evaluate_position
    test rax, rax
    jnz .fail
    stmxcsr [mxcsr_after]
    mov eax, [mxcsr_after]
    cmp eax, [mxcsr_test]
    jne .fail

%ifndef RAMVEX_WITH_VULKAN
    test ebp, 4
    jz .write_logits
    cmp r14d, 3
    jb .advance_pair
.write_logits:
%endif
    mov rsi, [session + Qwen3Session.logits]
    mov rdx, [model + Qwen3Model.vocab]
    shl rdx, 2
    call write_values
%ifdef RAMVEX_WITH_VULKAN
    test r14d, r14d
    jnz .advance_gpu
    cmp byte [gpu_decode_only], 0
    je .advance_gpu
    ; O primeiro passo confirmou K/V em CPU. A ativação do backend
    ; exige que qualquer checkpoint tenha sido encerrado.
    cmp qword [vulkan + Qwen3Vulkan.device + VulkanTransfer.device], 0
    jne .fail
    lea rdi, [session + Qwen3Session.cache]
    call kv_cache_checkpoint
    test rax, rax
    jnz .fail
    lea rdi, [vulkan]
    lea rsi, [session]
    xor edx, edx
    call qwen3_vulkan_enable
    cmp rax, -EBUSY
    jne .fail
    lea rdi, [session + Qwen3Session.cache]
    call kv_cache_rollback
    test rax, rax
    jnz .fail
    lea rdi, [vulkan]
    lea rsi, [session]
    xor edx, edx
    call qwen3_vulkan_enable
    test rax, rax
    jnz .fail
    lea rdi, [vulkan]
    lea rsi, [session]
    call qwen3_vulkan_enable_attention
    test rax, rax
    jnz .fail
    ; Testa a preservação de MXCSR pelos passos após as chamadas ao driver.
    ldmxcsr [mxcsr_test]
.advance_gpu:
    cmp dword [gpu_positions], 3
    jne .advance
%else
.advance_pair:
    test ebp, 2
    jz .advance
%endif
    test r14d, r14d
    jz .advance
    inc r14d
.advance:
    inc r14d
    cmp r14d, 5
    jb .token

%ifndef RAMVEX_WITH_VULKAN
    test ebp, 1
    jz .prefill
    lea rdi, [session]
    call qwen3_decode_enable_avx2
    cmp rax, -EBUSY
    jne .fail
.prefill:
    mov qword [next_id], -1
    lea rdi, [session]
    xor esi, esi
    xor edx, edx
    lea rcx, [next_id]
    call qwen3_decode_prefill_pair
    cmp rax, -ENOSPC
    jne .fail
    cmp qword [next_id], -1
    jne .fail
%endif

    ; Um passo sem logits confirma KV e conserva as contagens Vulkan.
    lea rdi, [session]
    xor esi, esi
    xor edx, edx
    call qwen3_decode_step
    test rax, rax
    jnz .fail
    lea rdi, [session]
    xor esi, esi
    lea rdx, [next_id]
    call qwen3_decode_step
    cmp rax, -ENOSPC
    jne .fail

    ; Grava K/V confirmados, inclusive os anteriores à falha injetada.
    xor r14d, r14d
.cache:
    lea rdi, [session + Qwen3Session.cache]
    mov esi, r14d
    lea rdx, [entry]
    call kv_cache_get
    test rax, rax
    jnz .fail
    mov rsi, [entry + KvEntry.key]
    mov rdx, [entry + KvEntry.length]
    call write_values
    mov rsi, [entry + KvEntry.value]
    mov rdx, [entry + KvEntry.length]
    call write_values
    inc r14d
    cmp r14d, 5
    jb .cache
    lea rdi, [session]
    call qwen3_decode_destroy
    test rax, rax
    jnz .fail
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [vulkan]
    xor ecx, ecx
.check_counters:
    cmp qword [rdi + rcx + Qwen3VulkanProjection.project], 0
    je .counts
    mov rax, [rdi + Qwen3Vulkan.device + VulkanTransfer.device]
    test rax, rax
    jz .fail
    cmp rax, [rdi + rcx + Qwen3VulkanProjection.matrix + VulkanTransfer.device]
    jne .fail
    mov rax, [rdi + Qwen3Vulkan.device + VulkanTransfer.queue]
    cmp rax, [rdi + rcx + Qwen3VulkanProjection.matrix + VulkanTransfer.queue]
    jne .fail
    lea rsi, [rdi + rcx + Qwen3VulkanProjection.matrix]
    cmp qword [rsi + VulkanMatvec.descriptor_pool], 0
    je .fail
    cmp qword [rsi + VulkanMatvec.descriptor_set], 0
    je .fail
    mov rdx, [rsi + VulkanMatvec.shared_program]
    lea rax, [rdi + Qwen3Vulkan.device + VulkanMatvecDevice.programs]
    cmp rdx, rax
    jb .fail
    add rax, VKM_FORMAT_COUNT * VulkanMatvecProgram_size
    cmp rdx, rax
    jae .fail
    mov rax, [rdx + VulkanMatvecProgram.pipeline]
    test rax, rax
    jz .fail
    cmp rax, [rsi + VulkanMatvec.program + VulkanMatvecProgram.pipeline]
    jne .fail
    mov rax, [rsi + VulkanMatvec.format]
    xor r8d, r8d
.compare_programs:
    cmp r8d, ecx
    jae .counts
    cmp qword [rdi + r8 + Qwen3VulkanProjection.project], 0
    je .next_program
    lea r9, [rdi + r8 + Qwen3VulkanProjection.matrix]
    cmp rax, [r9 + VulkanMatvec.format]
    sete r10b
    cmp rdx, [r9 + VulkanMatvec.shared_program]
    sete r11b
    cmp r10b, r11b
    jne .fail
.next_program:
    add r8d, Qwen3VulkanProjection_size
    jmp .compare_programs
.counts:
    mov edx, [gpu_positions]
    movzx eax, byte [gpu_decode_only]
    sub edx, eax
    xor esi, esi
    cmp ecx, Qwen3Vulkan.attn_out
    jne .check_up
    cmp qword [rdi + rcx + Qwen3VulkanProjection.error], -ENOTSUP
    jne .check_fault
    xor edx, edx
    mov rsi, -ENOTSUP
    jmp .check_projection
.check_up:
    cmp ecx, Qwen3Vulkan.up
    jne .check_fault
    cmp qword [vulkan + Qwen3Vulkan.paired_gate_up], 0
    je .check_fault
    xor edx, edx
.check_fault:
    cmp rcx, rbp
    jne .check_projection
    mov edx, 1
    mov esi, VK_TIMEOUT
.check_projection:
    cmp [rdi + rcx + Qwen3VulkanProjection.completed], rdx
    jne .fail
    cmp [rdi + rcx + Qwen3VulkanProjection.error], rsi
    jne .fail
    cmp rsi, VK_TIMEOUT
    jne .next_projection
    cmp qword [rdi + rcx + Qwen3VulkanProjection.matrix + VulkanTransfer.pending_length], 0
    je .fail
.next_projection:
    add ecx, Qwen3VulkanProjection_size
    cmp ecx, Qwen3Vulkan.paired_gate_up
    jb .check_counters
    call qwen3_vulkan_destroy
    test rax, rax
    jnz .fail
    cmp qword [vulkan + Qwen3Vulkan.device + VulkanTransfer.device], 0
    jne .fail
    cmp qword [vulkan + Qwen3Vulkan.device + VulkanTransfer.instance], 0
    jne .fail
    lea rdi, [vulkan + Qwen3Vulkan.device + VulkanMatvecDevice.programs]
    mov ecx, VKM_FORMAT_COUNT * VulkanMatvecProgram_size / 8
    xor eax, eax
    repe scasq
    jne .fail
%endif
    lea rdi, [model]
    call qwen3_model_unmap
    test rax, rax
    jnz .fail
    xor edi, edi
    jmp .exit
%ifdef RAMVEX_WITH_VULKAN
.run_full_gpu:
    lea rdi, [gpu]
    lea rsi, [model]
    mov edx, [gpu_full_positions]
    xor ecx, ecx
    xor r8d, r8d
    cmp byte [gpu_full], 2
    sete r8b
    call qwen3_gpu_init
    test rax, rax
    jnz .fail
    lea rdi, [gpu]
    mov rsi, [model + Qwen3Model.vocab]
    lea rdx, [next_id]
    call qwen3_gpu_step
    cmp rax, -EINVAL
    jne .fail
    cmp dword [gpu + Qwen3Gpu.confirmed], 0
    jne .fail
    mov r13, [gpu + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    lea r12, [prefix]
    xor r14d, r14d
.full_token:
    lea rdi, [gpu]
    mov rsi, [r12]
    add r12, 8
    lea rax, [prefix + 5 * 8]
    cmp r12, rax
    lea rax, [prefix]
    cmove r12, rax
    lea rdx, [next_id]
    call qwen3_gpu_step
    test rax, rax
    jnz .fail
    mov edx, [gpu + Qwen3Gpu.logits]
    lea rsi, [r13 + rdx * 4]
    mov rdx, [model + Qwen3Model.vocab]
    shl rdx, 2
    call write_values
    inc r14d
    cmp r14d, [gpu_full_positions]
    jb .full_token
    lea rdi, [gpu]
    xor esi, esi
    xor edx, edx
    call qwen3_gpu_step
    cmp rax, -ENOSPC
    jne .fail
    mov rbx, [gpu + Qwen3Gpu.kv_groups]
    mov r15d, [gpu + Qwen3Gpu.kv_count]
.invalidate_gpu_cache:
    lea rdi, [gpu]
    lea rsi, [rbx + Qwen3GpuCache.buffer]
    mov rdx, VK_WHOLE_SIZE
    call vkt_invalidate_buffer
    test eax, eax
    jnz .fail
    add rbx, Qwen3GpuCache_size
    dec r15d
    jnz .invalidate_gpu_cache
    xor r14d, r14d
.full_cache:
    xor ebp, ebp
    call .full_cache_layers
    mov ebp, 1
    call .full_cache_layers
    inc r14d
    cmp r14d, [gpu_full_positions]
    jb .full_cache
    lea rdi, [gpu]
    call qwen3_gpu_destroy
    test rax, rax
    jnz .fail
    lea rdi, [model]
    call qwen3_model_unmap
    test rax, rax
    jnz .fail
    xor edi, edi
    jmp .exit
.full_cache_layers:
    sub rsp, 8
    xor r15d, r15d
    mov rbx, [model + Qwen3Model.kv_width]
.full_cache_layer:
    mov eax, r14d
    xor edx, edx
    div dword [gpu + Qwen3Gpu.kv_page_positions]
    mov r13d, edx
    mov edx, eax
    lea rdi, [gpu]
    mov esi, r15d
    call qwen3_gpu_cache_location
    mov rsi, [rax + Qwen3GpuCache.buffer + VulkanTransferBuffer.mapped]
    mov ecx, [rax + Qwen3GpuCache.value_words]
    imul ecx, ebp
    add rdx, rcx
    mov rcx, rbx
    imul rcx, r13
    add rdx, rcx
    lea rsi, [rsi + rdx * 4]
    lea rdx, [rbx * 4]
    call write_values
    inc r15d
    cmp r15, [model + Qwen3Model.depth]
    jb .full_cache_layer
    add rsp, 8
    ret
%endif
%ifndef RAMVEX_WITH_VULKAN
.skip:
    mov edi, 77
    jmp .exit
%endif
.fail:
    mov edi, 1
.exit:
    mov eax, SYS_exit_group
    syscall

write_values:
    mov eax, SYS_write
    mov edi, 1
    syscall
    cmp rax, -EINTR
    je write_values
    test rax, rax
    jle _start.fail
    add rsi, rax
    sub rdx, rax
    jnz write_values
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
