bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"

extern cli_parse_id, cli_map_path, cli_write_id, cli_format_id
extern qwen3_model_map_fd, qwen3_model_unmap
extern qwen3_decode_init, qwen3_decode_destroy, qwen3_decode_step
extern qwen3_decode_enable_avx2
extern qwen3_decode_enable_threads
extern qwen3_decode_prefill_pair
global qwen3_generate_cli:function

%ifdef RAMVEX_WITH_VULKAN
%include "qwen3_vulkan.inc"
%include "qwen3_gpu.inc"
extern qwen3_vulkan_enable, qwen3_vulkan_destroy
extern qwen3_vulkan_enable_attention
extern qwen3_gpu_init, qwen3_gpu_step, qwen3_gpu_destroy
%define VULKAN_USAGE "vulkan|vulkan-decode|vulkan-only"
%define GPU_WEIGHTS_USAGE " [--weights-device-local]"
%else
%define VULKAN_USAGE "vulkan"
%define GPU_WEIGHTS_USAGE ""
%endif

OPTION_BACKEND equ 0
OPTION_GPU_INDEX equ 1
NOTICE_GPU equ 2
NOTICE_FALLBACK equ 3
NOTICE_GPU_DOWN equ 4
NOTICE_GPU_GATE equ 5
NOTICE_GPU_UP equ 6
NOTICE_GPU_GATE_UP equ 7
OPTION_AVX2 equ 8
OPTION_TIMINGS equ 9
OPTION_PREFILL equ 10
OPTION_PREFILL_SERIAL equ 11
OPTION_THREADS equ 12
NOTICE_GPU_ATTN_OUT equ 13
OPTION_VULKAN equ 14
OPTION_VULKAN_DECODE equ 15
OPTION_VULKAN_ONLY equ 16
OPTION_LOCAL_WEIGHTS equ 17

%macro gpu_projection_notice 3
    cmp qword [rsp + CliFrame.vulkan + Qwen3Vulkan.%1 + Qwen3VulkanProjection.completed], 0
    je %%done
    bts dword [rsp + CliFrame.options], %2
    jc %%done
    lea rsi, [%3]
    mov edx, %3_len
    call write_notice
%%done:
%endmacro

%macro gpu_fallback_notice 0
    lea rsi, [gpu_fallback]
    mov edx, gpu_fallback_len
    call write_notice
    bts dword [rsp + CliFrame.options], NOTICE_FALLBACK
%endmacro

%macro elapsed_notice 3
    lea rsi, [%1]
    mov edx, %1_len
    call write_notice
    mov rsi, [rsp + CliFrame.%3]
    sub rsi, [rsp + CliFrame.%2]
    lea rdi, [rsp + CliFrame.print_buffer]
    mov edx, 10
    call cli_format_id
    call write_notice
%endmacro

struc CliFrame
 .model: resb Qwen3Model_size
 .session: resb Qwen3Session_size
 .capacity: resq 1
 .next_id: resq 1
 .print_buffer: resb 32
 .options: resd 1
 .gpu_index: resd 1
 .prefer_gpu: resq 1
 .threads: resq 1
 .map_start: resq 1
 .map_end: resq 1
 .prefill_start: resq 1
 .prefill_end: resq 1
%ifdef RAMVEX_WITH_VULKAN
 .vulkan: resb Qwen3Vulkan_size
 .gpu: resb Qwen3Gpu_size
%endif
endstruc
frame_bytes equ (CliFrame_size + 15) & -16

section .rodata
usage: db "Uso: ramvex qwen3-generate <modelo.gguf> <quantidade> <id> [id ...] [--backend auto|cpu|avx2|", VULKAN_USAGE, "] [--gpu-index N] [--threads N] [--prefill batch|serial] [--timings]", GPU_WEIGHTS_USAGE, 10
usage_len equ $ - usage
timings_option: db "--timings", 0
timings_option_len equ $ - timings_option
prefill_option: db "--prefill", 0
prefill_option_len equ $ - prefill_option
threads_option: db "--threads", 0
threads_option_len equ $ - threads_option
batch_mode: db "batch", 0
batch_mode_len equ $ - batch_mode
serial_mode: db "serial", 0
serial_mode_len equ $ - serial_mode
map_ns: db "Qwen3 map_ns="
map_ns_len equ $ - map_ns
setup_ns: db "Qwen3 setup_ns="
setup_ns_len equ $ - setup_ns
prefill_ns: db "Qwen3 prefill_ns="
prefill_ns_len equ $ - prefill_ns
backend_option: db "--backend", 0
backend_option_len equ $ - backend_option
gpu_option: db "--gpu-index", 0
gpu_option_len equ $ - gpu_option
auto_mode: db "auto", 0
auto_mode_len equ $ - auto_mode
cpu_mode: db "cpu", 0
cpu_mode_len equ $ - cpu_mode
avx2_mode: db "avx2", 0
avx2_mode_len equ $ - avx2_mode
vulkan_mode: db "vulkan", 0
vulkan_mode_len equ $ - vulkan_mode
avx2_fallback: db "Qwen3: AVX2 indisponível. Projeções na CPU escalar.", 10
avx2_fallback_len equ $ - avx2_fallback
gpu_init_error: db "Qwen3: não foi possível iniciar a GPU Vulkan solicitada. Confira gpu-info --details e o formato das projeções.", 10
gpu_init_error_len equ $ - gpu_init_error
gpu_fallback: db "Qwen3: projeção na CPU após falha ou indisponibilidade do Vulkan.", 10
gpu_fallback_len equ $ - gpu_fallback
%ifdef RAMVEX_WITH_VULKAN
local_weights_option: db "--weights-device-local", 0
local_weights_option_len equ $ - local_weights_option
vulkan_decode_mode: db "vulkan-decode", 0
vulkan_decode_mode_len equ $ - vulkan_decode_mode
vulkan_only_mode: db "vulkan-only", 0
vulkan_only_mode_len equ $ - vulkan_only_mode
gpu_only_notice: db "Qwen3: prefill e decode calculados integralmente via Vulkan.", 10
gpu_only_notice_len equ $ - gpu_only_notice
gpu_only_init_error: db "Qwen3: falha ao inicializar o modo Vulkan integral. Erro "
gpu_only_init_error_len equ $ - gpu_only_init_error
gpu_only_step_error: db "Qwen3: falha durante a geração Vulkan integral. Erro "
gpu_only_step_error_len equ $ - gpu_only_step_error
minus: db "-"
gpu_success: db "Qwen3: logits calculados via Vulkan.", 10
gpu_success_len equ $ - gpu_success
gpu_down_success: db "Qwen3: ffn_down da última camada calculado via Vulkan.", 10
gpu_down_success_len equ $ - gpu_down_success
gpu_gate_success: db "Qwen3: ffn_gate da última camada calculado via Vulkan.", 10
gpu_gate_success_len equ $ - gpu_gate_success
gpu_up_success: db "Qwen3: ffn_up da última camada calculado via Vulkan.", 10
gpu_up_success_len equ $ - gpu_up_success
gpu_gate_up_success: db "Qwen3: ffn_gate e ffn_up da última camada calculados em um despacho Vulkan.", 10
gpu_gate_up_success_len equ $ - gpu_gate_up_success
gpu_attn_out_success: db "Qwen3: attn_output da última camada calculado via Vulkan.", 10
gpu_attn_out_success_len equ $ - gpu_attn_out_success
%endif
bad_model: db "Qwen3: falha ao carregar GGUF. Inspecione a arquitetura e os pesos com gguf-info.", 10
bad_model_len equ $ - bad_model
bad_context: db "Qwen3: prefixo e geração excedem o contexto do modelo.", 10
bad_context_len equ $ - bad_context
bad_id: db "Qwen3: ID inválido ou fora do vocabulário.", 10
bad_id_len equ $ - bad_id
bad_decode: db "Qwen3: falha de memória ou cálculo durante a geração em CPU.", 10
bad_decode_len equ $ - bad_decode
bad_clock: db "Qwen3: falha ao consultar o relógio monotônico.", 10
bad_clock_len equ $ - bad_clock
bad_threads: db "Qwen3: falha ao iniciar a quantidade de threads de CPU solicitada.", 10
bad_threads_len equ $ - bad_threads

section .text

; rdi = argv sem o comando, rsi = quantidade de argumentos.
qwen3_generate_cli:
    cmp rsi, 3
    jb show_usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, frame_bytes
    mov rbx, rdi
    mov r15, rsi
    xor eax, eax
    mov rdi, rsp
    mov ecx, frame_bytes / 8
    rep stosq
%ifdef RAMVEX_WITH_VULKAN
    mov qword [rsp + CliFrame.prefer_gpu], 1
%endif
    mov r12d, 2
.find_options:
    cmp r12, r15
    je .options_done
    mov rsi, [rbx + r12 * 8]
    cmp byte [rsi], '-'
    jne .next_id_arg
    cmp byte [rsi + 1], '-'
    je .options_start
.next_id_arg:
    inc r12
    jmp .find_options
.options_start:
    cmp r12, 3
    jb .bad_options
    mov r14, r12
.option:
    cmp r14, r15
    je .options_done
    mov rsi, [rbx + r14 * 8]
    lea rdi, [timings_option]
    mov ecx, timings_option_len
    repe cmpsb
    jne .option_local_weights
    bts dword [rsp + CliFrame.options], OPTION_TIMINGS
    jc .bad_options
    inc r14
    jmp .option
.option_local_weights:
%ifdef RAMVEX_WITH_VULKAN
    mov rsi, [rbx + r14 * 8]
    lea rdi, [local_weights_option]
    mov ecx, local_weights_option_len
    repe cmpsb
    jne .option_with_value
    bts dword [rsp + CliFrame.options], OPTION_LOCAL_WEIGHTS
    jc .bad_options
    inc r14
    jmp .option
%endif
.option_with_value:
    lea rax, [r14 + 1]
    cmp rax, r15
    jae .bad_options
    mov rsi, [rbx + r14 * 8]
    lea rdi, [backend_option]
    mov ecx, backend_option_len
    repe cmpsb
    jne .prefill_option
    bts dword [rsp + CliFrame.options], OPTION_BACKEND
    jc .bad_options
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [cpu_mode]
    mov ecx, cpu_mode_len
    repe cmpsb
    je .use_cpu
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [avx2_mode]
    mov ecx, avx2_mode_len
    repe cmpsb
    jne .gpu_mode
    bts dword [rsp + CliFrame.options], OPTION_AVX2
.use_cpu:
    mov qword [rsp + CliFrame.prefer_gpu], 0
    jmp .next_option
.gpu_mode:
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [auto_mode]
    mov ecx, auto_mode_len
    repe cmpsb
    je .use_gpu
%ifdef RAMVEX_WITH_VULKAN
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [vulkan_only_mode]
    mov ecx, vulkan_only_mode_len
    repe cmpsb
    jne .try_vulkan_decode
    bts dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jmp .use_gpu
.try_vulkan_decode:
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [vulkan_decode_mode]
    mov ecx, vulkan_decode_mode_len
    repe cmpsb
    jne .explicit_gpu
    bts dword [rsp + CliFrame.options], OPTION_VULKAN_DECODE
    jmp .use_gpu
.explicit_gpu:
%endif
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [vulkan_mode]
    mov ecx, vulkan_mode_len
    repe cmpsb
    jne .bad_options
    bts dword [rsp + CliFrame.options], OPTION_VULKAN
.use_gpu:
    mov qword [rsp + CliFrame.prefer_gpu], 1
    jmp .next_option
.prefill_option:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [prefill_option]
    mov ecx, prefill_option_len
    repe cmpsb
    jne .threads_option
    bts dword [rsp + CliFrame.options], OPTION_PREFILL
    jc .bad_options
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [batch_mode]
    mov ecx, batch_mode_len
    repe cmpsb
    je .next_option
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [serial_mode]
    mov ecx, serial_mode_len
    repe cmpsb
    jne .bad_options
    bts dword [rsp + CliFrame.options], OPTION_PREFILL_SERIAL
    jmp .next_option
.threads_option:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [threads_option]
    mov ecx, threads_option_len
    repe cmpsb
    jne .gpu_index
    bts dword [rsp + CliFrame.options], OPTION_THREADS
    jc .bad_options
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    jc .bad_options
    test rax, rax
    jz .bad_options
    cmp rax, CPU_ROW_MAX_THREADS
    ja .bad_options
    mov [rsp + CliFrame.threads], rax
    jmp .next_option
.gpu_index:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [gpu_option]
    mov ecx, gpu_option_len
    repe cmpsb
    jne .bad_options
    bts dword [rsp + CliFrame.options], OPTION_GPU_INDEX
    jc .bad_options
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    jc .bad_options
    mov edx, 0xffffffff
    cmp rax, rdx
    ja .bad_options
    mov [rsp + CliFrame.gpu_index], eax
.next_option:
    add r14, 2
    jmp .option
.options_done:
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_LOCAL_WEIGHTS
    jnc .validate_gpu_index
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jnc .bad_options
.validate_gpu_index:
%endif
    bt dword [rsp + CliFrame.options], OPTION_GPU_INDEX
    jnc .quantity
    cmp qword [rsp + CliFrame.prefer_gpu], 0
    je .bad_options

.quantity:
    mov rdi, [rbx + 8]
    call cli_parse_id
    jc .bad_id
    test rax, rax
    jz .bad_id
    mov r13, rax
    mov rsi, r12
    sub rsi, 3
    add rsi, r13
    jc .bad_context
    mov [rsp + CliFrame.capacity], rsi

    bt dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .map_model
    call clock_ns
    test rax, rax
    js .bad_clock
    mov [rsp + CliFrame.map_start], rax
.map_model:
    lea rdi, [rsp + CliFrame.model]
    mov rsi, [rbx]
    lea rdx, [qwen3_model_map_fd]
    call cli_map_path
    test rax, rax
    jnz .bad_model
    bt dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .check_context
    call clock_ns
    test rax, rax
    js .bad_clock
    mov [rsp + CliFrame.map_end], rax
.check_context:
    mov rdx, [rsp + CliFrame.capacity]
    cmp rdx, [rsp + CliFrame.model + Qwen3Model.context]
    ja .bad_context

    mov r14d, 2
.validate_prefix:
    mov rdi, [rbx + r14 * 8]
    call cli_parse_id
    jc .bad_id
    cmp rax, [rsp + CliFrame.model + Qwen3Model.vocab]
    jae .bad_id
    inc r14
    cmp r14, r12
    jb .validate_prefix
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jc .gpu_init
%endif
    mov rdx, [rsp + CliFrame.capacity]
    lea rdi, [rsp + CliFrame.session]
    lea rsi, [rsp + CliFrame.model]
    call qwen3_decode_init
    test rax, rax
    jnz .bad_decode

    cmp qword [rsp + CliFrame.threads], 1
    jbe .choose_backend
    lea rdi, [rsp + CliFrame.session]
    mov rsi, [rsp + CliFrame.threads]
    call qwen3_decode_enable_threads
    test rax, rax
    jnz .bad_threads
.choose_backend:
    cmp qword [rsp + CliFrame.prefer_gpu], 0
    jne .try_avx2
    bt dword [rsp + CliFrame.options], OPTION_AVX2
    jnc .check_gpu
.try_avx2:
    ; As projeções que passam pela CPU também aproveitam AVX2 no modo Vulkan.
    lea rdi, [rsp + CliFrame.session]
    call qwen3_decode_enable_avx2
    test rax, rax
    jz .check_gpu
    cmp rax, -ENOTSUP
    jne .bad_decode
    bt dword [rsp + CliFrame.options], OPTION_AVX2
    jnc .check_gpu
    lea rsi, [avx2_fallback]
    mov edx, avx2_fallback_len
    call write_notice
.check_gpu:
    cmp qword [rsp + CliFrame.prefer_gpu], 0
    je .start_prefix
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_DECODE
    jc .start_prefix
    bt dword [rsp + CliFrame.options], OPTION_VULKAN
    setnc al
    movzx eax, al
    mov [rsp + CliFrame.vulkan + Qwen3Vulkan.skip_bf16], rax
    lea rdi, [rsp + CliFrame.vulkan]
    lea rsi, [rsp + CliFrame.session]
    mov edx, [rsp + CliFrame.gpu_index]
    call qwen3_vulkan_enable
    test rax, rax
    jz .start_prefix
%endif
    bt dword [rsp + CliFrame.options], OPTION_GPU_INDEX
    jc .bad_gpu
    gpu_fallback_notice
.start_prefix:
    bt dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .prefix_begin
    call clock_ns
    test rax, rax
    js .bad_clock
    mov [rsp + CliFrame.prefill_start], rax
.prefix_begin:
    mov r14d, 2
.prefix:
    bt dword [rsp + CliFrame.options], OPTION_PREFILL_SERIAL
    jc .one_token
    lea rax, [r14 + 2]
    cmp rax, r12
    ja .one_token
    mov rdi, [rbx + r14 * 8]
    call cli_parse_id
    mov r15, rax
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    add r14, 2
    lea rdi, [rsp + CliFrame.session]
    mov rsi, r15
    mov rdx, rax
    xor ecx, ecx
    lea r8, [rsp + CliFrame.next_id]
    cmp r14, r12
    cmove rcx, r8
    call qwen3_decode_prefill_pair
    jmp .prefix_done
.one_token:
    mov rdi, [rbx + r14 * 8]
    call cli_parse_id
    inc r14
    lea rdi, [rsp + CliFrame.session]
    mov rsi, rax
    xor edx, edx
    lea rcx, [rsp + CliFrame.next_id]
    cmp r14, r12
    cmove rdx, rcx
    call qwen3_decode_step
.prefix_done:
    test rax, rax
    jnz .bad_decode
    cmp r14, r12
    jb .prefix
    bt dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .emit
    call clock_ns
    test rax, rax
    js .bad_clock
    mov [rsp + CliFrame.prefill_end], rax

.emit:
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jc .write_id
    gpu_projection_notice output, NOTICE_GPU, gpu_success
    cmp qword [rsp + CliFrame.vulkan + Qwen3Vulkan.paired_gate_up], 0
    je .separate_gate_up
    gpu_projection_notice gate, NOTICE_GPU_GATE_UP, gpu_gate_up_success
    jmp .down_notice
.separate_gate_up:
    gpu_projection_notice gate, NOTICE_GPU_GATE, gpu_gate_success
    gpu_projection_notice up, NOTICE_GPU_UP, gpu_up_success
.down_notice:
    gpu_projection_notice down, NOTICE_GPU_DOWN, gpu_down_success
    gpu_projection_notice attn_out, NOTICE_GPU_ATTN_OUT, gpu_attn_out_success

    bt dword [rsp + CliFrame.options], NOTICE_FALLBACK
    jc .write_id
    lea rcx, [rsp + CliFrame.vulkan]
    lea r8, [rcx + Qwen3Vulkan.paired_gate_up]
.check_projection:
    mov rax, [rcx + Qwen3VulkanProjection.error]
    cmp rax, -ENOTSUP
    je .next_projection
    test rax, rax
    jnz .fallback_notice
.next_projection:
    add rcx, Qwen3VulkanProjection_size
    cmp rcx, r8
    jb .check_projection
    jmp .write_id
.fallback_notice:
    gpu_fallback_notice
.write_id:
%endif
    lea rdi, [rsp + CliFrame.print_buffer]
    mov rsi, [rsp + CliFrame.next_id]
    mov edx, 10
    call cli_write_id
    test eax, eax
    jnz .io_error
    btr dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .next
    elapsed_notice map_ns, map_start, map_end
    elapsed_notice setup_ns, map_end, prefill_start
    elapsed_notice prefill_ns, prefill_start, prefill_end
.next:
    dec r13
    jz .success
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jc .gpu_next
    btr dword [rsp + CliFrame.options], OPTION_VULKAN_DECODE
    jnc .enable_attention
    lea rdi, [rsp + CliFrame.vulkan]
    lea rsi, [rsp + CliFrame.session]
    mov edx, [rsp + CliFrame.gpu_index]
    call qwen3_vulkan_enable
    test rax, rax
    jz .enable_attention
    bt dword [rsp + CliFrame.options], OPTION_GPU_INDEX
    jc .bad_gpu
    gpu_fallback_notice
    jmp .decode_next
.enable_attention:
    cmp qword [rsp + CliFrame.vulkan + Qwen3Vulkan.attention_weight], 0
    je .decode_next
    lea rdi, [rsp + CliFrame.vulkan]
    lea rsi, [rsp + CliFrame.session]
    call qwen3_vulkan_enable_attention
.decode_next:
%endif
    lea rdi, [rsp + CliFrame.session]
    mov rsi, [rsp + CliFrame.next_id]
    lea rdx, [rsp + CliFrame.next_id]
    call qwen3_decode_step
    test rax, rax
    jz .emit
    jmp .bad_decode
%ifdef RAMVEX_WITH_VULKAN
.gpu_init:
    lea rdi, [rsp + CliFrame.gpu]
    lea rsi, [rsp + CliFrame.model]
    mov rdx, [rsp + CliFrame.capacity]
    mov ecx, [rsp + CliFrame.gpu_index]
    xor r8d, r8d
    bt dword [rsp + CliFrame.options], OPTION_LOCAL_WEIGHTS
    setc r8b
    call qwen3_gpu_init
    test rax, rax
    jnz .bad_gpu_only_init
    bt dword [rsp + CliFrame.options], OPTION_TIMINGS
    jnc .gpu_prefix_begin
    call clock_ns
    test rax, rax
    js .bad_clock
    mov [rsp + CliFrame.prefill_start], rax
.gpu_prefix_begin:
    mov r14d, 2
.gpu_prefix:
    mov rdi, [rbx + r14 * 8]
    call cli_parse_id
    inc r14
    lea rdi, [rsp + CliFrame.gpu]
    mov rsi, rax
    xor edx, edx
    lea rcx, [rsp + CliFrame.next_id]
    cmp r14, r12
    cmove rdx, rcx
    call qwen3_gpu_step
    test rax, rax
    jnz .bad_gpu_only_step
    cmp r14, r12
    jb .gpu_prefix
    lea rsi, [gpu_only_notice]
    mov edx, gpu_only_notice_len
    call write_notice
    xor eax, eax
    jmp .prefix_done
.gpu_next:
    lea rdi, [rsp + CliFrame.gpu]
    mov rsi, [rsp + CliFrame.next_id]
    lea rdx, [rsp + CliFrame.next_id]
    call qwen3_gpu_step
    test rax, rax
    jz .emit
.bad_gpu_only_step:
    lea rsi, [gpu_only_step_error]
    mov edx, gpu_only_step_error_len
    jmp .report_gpu_status
.bad_gpu_only_init:
    lea rsi, [gpu_only_init_error]
    mov edx, gpu_only_init_error_len
.report_gpu_status:
    mov r14, rax
    call write_notice
    mov rsi, r14
    test rsi, rsi
    jns .print_status
    lea rsi, [minus]
    mov edx, 1
    call write_notice
    mov rsi, r14
    neg rsi
.print_status:
    lea rdi, [rsp + CliFrame.print_buffer]
    mov edx, 10
    call cli_format_id
    call write_notice
    jmp .io_error
%endif
.bad_decode:
    lea rsi, [bad_decode]
    mov edx, bad_decode_len
    jmp .report
.bad_clock:
    lea rsi, [bad_clock]
    mov edx, bad_clock_len
    jmp .report
.bad_threads:
    lea rsi, [bad_threads]
    mov edx, bad_threads_len
    jmp .report
.bad_model:
    lea rsi, [bad_model]
    mov edx, bad_model_len
    jmp .report
.bad_gpu:
    lea rsi, [gpu_init_error]
    mov edx, gpu_init_error_len
    jmp .report
.bad_context:
    lea rsi, [bad_context]
    mov edx, bad_context_len
    jmp .report
.bad_id:
    lea rsi, [bad_id]
    mov edx, bad_id_len
.report:
    call write_notice
.io_error:
    mov r15d, 1
    jmp .cleanup
.bad_options:
    call show_usage
    mov r15d, eax
    jmp .cleanup
.success:
    xor r15d, r15d
.cleanup:
    lea rdi, [rsp + CliFrame.session]
    call qwen3_decode_destroy
    test rax, rax
    setnz r14b
%ifdef RAMVEX_WITH_VULKAN
    bt dword [rsp + CliFrame.options], OPTION_VULKAN_ONLY
    jnc .destroy_hybrid
    lea rdi, [rsp + CliFrame.gpu]
    call qwen3_gpu_destroy
    jmp .gpu_destroyed
.destroy_hybrid:
    lea rdi, [rsp + CliFrame.vulkan]
    call qwen3_vulkan_destroy
.gpu_destroyed:
    test rax, rax
    setnz al
    or r14b, al
%endif
    lea rdi, [rsp + CliFrame.model]
    call qwen3_model_unmap
    test rax, rax
    setnz al
    or al, r14b
    movzx eax, al
    or eax, r15d
    add rsp, frame_bytes
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
show_usage:
    lea rsi, [usage]
    mov edx, usage_len
    sub rsp, 8
    call write_notice
    add rsp, 8
    mov eax, 2
    ret

; rsi, rdx = texto e tamanho. Avisos via stderr, separados dos IDs.
write_notice:
    mov eax, SYS_write
    mov edi, 2
    syscall
    ret

; RAX recebe nanossegundos do relógio monotônico ou -errno.
clock_ns:
    sub rsp, 16
    mov eax, SYS_clock_gettime
    mov edi, CLOCK_MONOTONIC
    mov rsi, rsp
    syscall
    test rax, rax
    js .return
    imul rax, [rsp], 1000000000
    add rax, [rsp + 8]
.return:
    add rsp, 16
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
