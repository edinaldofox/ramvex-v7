bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"
%include "spm_vocab.inc"
%ifdef RAMVEX_WITH_VULKAN
%include "stories_vulkan.inc"
extern stories_vulkan_enable_on_device, stories_vulkan_destroy
%endif

extern cli_parse_id, cli_map_path, cli_write_stdout, cli_unsupported_gguf
extern arena_init, arena_alloc, arena_destroy
extern stories_model_map_fd, stories_model_unmap
extern stories_decode_init, stories_decode_prefill, stories_decode_destroy, stories_generate_greedy
extern stories_generate_sample, stories_decode_enable_avx2
extern spm_vocab_init, spm_vocab_destroy, spm_vocab_special_tokens
extern spm_tokenize, spm_tokenize_workspace_size, spm_detokenize, spm_detokenize_continuation
extern utf8_scalar_width
global stories_text_cli:function

struc TextFrame
 .model: resb StoriesModel_size
 .vocab: resb SpmVocab_size
 .special: resb SpmSpecialTokens_size
 .arena: resb Arena_size
 .session: resb StoriesDecode_size
 .history: resq STORIES_CONTEXT + 1
 .sampler: resb StoriesSampler_size
 .detokenizer: resq 1
 .window: resq 1
 .options: resq 1
 .gpu_index: resq 1
%ifdef RAMVEX_WITH_VULKAN
 .vulkan: resb StoriesVulkan_size
%endif
endstruc
TEXT_FRAME_STACK_SIZE equ (TextFrame_size + 15) & -16

BACKEND_OPTION equ 4
VULKAN_OPTION equ 8
AVX2_OPTION equ 16
AVX2_ENABLED equ 32
GPU_INDEX_OPTION equ 64
AUTO_BACKEND_OPTION equ 128

section .rodata
usage: db 'ramvex stories-complete <modelo.gguf> <máximo de tokens> "prompt" [--draft-window <0..8|auto>] [--sample-seed <uint64>] [--backend <auto|cpu|avx2|vulkan>] [--gpu-index <índice>]', 10
usage_len equ $ - usage
window_option: db "--draft-window", 0
window_option_len equ $ - window_option
auto_window: db "auto", 0
auto_window_len equ $ - auto_window
seed_option: db "--sample-seed", 0
seed_option_len equ $ - seed_option
backend_option: db "--backend", 0
backend_option_len equ $ - backend_option
gpu_index_option: db "--gpu-index", 0
gpu_index_option_len equ $ - gpu_index_option
cpu_backend: db "cpu", 0
cpu_backend_len equ $ - cpu_backend
avx2_backend: db "avx2", 0
avx2_backend_len equ $ - avx2_backend
avx2_used: db "Stories260K: AVX2/FMA habilitado para as projeções.", 10
avx2_used_len equ $ - avx2_used
avx2_fallback: db "Stories260K: CPU escalar após indisponibilidade de AVX2/FMA.", 10
avx2_fallback_len equ $ - avx2_fallback
vulkan_backend: db "vulkan", 0
vulkan_backend_len equ $ - vulkan_backend
auto_backend: db "auto", 0
auto_backend_len equ $ - auto_backend
vulkan_used: db "Stories260K: logits calculados via Vulkan.", 10
vulkan_used_len equ $ - vulkan_used
vulkan_fallback: db "Stories260K: projeção na CPU após falha ou indisponibilidade do Vulkan.", 10
vulkan_fallback_len equ $ - vulkan_fallback
%ifdef RAMVEX_WITH_VULKAN
vulkan_open_failed: db "Vulkan: falha ao inicializar a projeção. Confira gpu-info --details.", 10
vulkan_open_failed_len equ $ - vulkan_open_failed
vulkan_no_compute: db "Vulkan: nenhuma GPU com fila compute encontrada. Confira gpu-info --details.", 10
vulkan_no_compute_len equ $ - vulkan_no_compute
vulkan_no_driver: db "Vulkan: o carregador não encontrou um driver compatível.", 10
vulkan_no_driver_len equ $ - vulkan_no_driver
vulkan_run_failed: db "Vulkan: falha durante a projeção já inicializada.", 10
vulkan_run_failed_len equ $ - vulkan_run_failed
%else
cpu_only_build: db "Vulkan: use o binário ramvex-vulkan para detectar a GPU.", 10
cpu_only_build_len equ $ - cpu_only_build
%endif
bad_gpu: db "Não foi possível iniciar a GPU Vulkan solicitada. Confira a lista em gpu-info.", 10
bad_gpu_len equ $ - bad_gpu
bad_completion: db "Falha ao completar o texto com o GGUF de Stories260K.", 10
bad_completion_len equ $ - bad_completion
bad_context: db "O prompt com BOS excede o limite de 128 posições de Stories260K.", 10
bad_context_len equ $ - bad_context
replacement: db 0xef, 0xbf, 0xbd
replacement_len equ $ - replacement

section .text

; rdi = argumentos após stories-complete, rsi = quantidade. Retorna status.
; Monta toda a continuação antes de escrever a saída.
stories_text_cli:
    cmp rsi, 3
    jb .show_usage
    cmp rsi, 11
    ja .show_usage
    test sil, 1
    jz .show_usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, TEXT_FRAME_STACK_SIZE
    mov rbx, rdi
    mov r12, [rdi]
    mov r13, [rdi + 16]
    mov r15, rsi
    mov rdi, rsp
    mov ecx, TextFrame_size / 8
    xor eax, eax
    rep stosq
    mov r14d, 3
.option:
    cmp r14, r15
    je .limit
    mov rsi, [rbx + r14 * 8]
    lea rdi, [window_option]
    mov ecx, window_option_len
    repe cmpsb
    jne .seed_option
    bts qword [rsp + TextFrame.options], 0
    jc .bad_arguments
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [auto_window]
    mov ecx, auto_window_len
    repe cmpsb
    mov rax, STORIES_WINDOW_AUTO
    je .store_window
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    jc .bad_arguments
    cmp rax, STORIES_BATCH_SIZE
    ja .bad_arguments
.store_window:
    mov [rsp + TextFrame.window], rax
    jmp .next_option
.seed_option:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [seed_option]
    mov ecx, seed_option_len
    repe cmpsb
    jne .backend_option
    bts qword [rsp + TextFrame.options], 1
    jc .bad_arguments
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    jc .bad_arguments
    mov [rsp + TextFrame.sampler + StoriesSampler.seed], rax
    jmp .next_option
.backend_option:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [backend_option]
    mov ecx, backend_option_len
    repe cmpsb
    jne .gpu_index_option
    bts qword [rsp + TextFrame.options], 2
    jc .bad_arguments
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [cpu_backend]
    mov ecx, cpu_backend_len
    repe cmpsb
    je .next_option
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [avx2_backend]
    mov ecx, avx2_backend_len
    repe cmpsb
    jne .vulkan_option
    or byte [rsp + TextFrame.options], AVX2_OPTION
    jmp .next_option
.vulkan_option:
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [vulkan_backend]
    mov ecx, vulkan_backend_len
    repe cmpsb
    jne .auto_option
    or byte [rsp + TextFrame.options], VULKAN_OPTION
    jmp .next_option
.auto_option:
    mov rsi, [rbx + r14 * 8 + 8]
    lea rdi, [auto_backend]
    mov ecx, auto_backend_len
    repe cmpsb
    jne .bad_arguments
    or byte [rsp + TextFrame.options], AUTO_BACKEND_OPTION | VULKAN_OPTION
    jmp .next_option
.gpu_index_option:
    mov rsi, [rbx + r14 * 8]
    lea rdi, [gpu_index_option]
    mov ecx, gpu_index_option_len
    repe cmpsb
    jne .bad_arguments
    bts qword [rsp + TextFrame.options], 6
    jc .bad_arguments
    mov rdi, [rbx + r14 * 8 + 8]
    call cli_parse_id
    jc .bad_arguments
    mov edx, 0xffffffff
    cmp rax, rdx
    ja .bad_arguments
    mov [rsp + TextFrame.gpu_index], rax
.next_option:
    add r14, 2
    jmp .option
.limit:
    mov eax, [rsp + TextFrame.options]
    and eax, GPU_INDEX_OPTION | VULKAN_OPTION
    cmp eax, GPU_INDEX_OPTION
    je .bad_arguments
%ifdef RAMVEX_WITH_VULKAN
    test byte [rsp + TextFrame.options], BACKEND_OPTION
    jnz .parse_limit
    or byte [rsp + TextFrame.options], AUTO_BACKEND_OPTION | VULKAN_OPTION
.parse_limit:
%endif
    mov rdi, [rbx + 8]
    call cli_parse_id
    jc .bad_arguments
    test rax, rax
    jz .bad_arguments
    mov r15, rax

    lea rdi, [rsp + TextFrame.model]
    mov rsi, r12
    lea rdx, [stories_model_map_fd]
    call cli_map_path
    test rax, rax
    jnz .release
    lea rdi, [rsp + TextFrame.vocab]
    lea rsi, [rsp + TextFrame.model + StoriesModel.file]
    call spm_vocab_init
    test rax, rax
    jnz .release
    cmp qword [rsp + TextFrame.vocab + SpmVocab.count], STORIES_VOCABULARY
    jne .bad_vocab
    lea rdi, [rsp + TextFrame.vocab]
    lea rsi, [rsp + TextFrame.special]
    call spm_vocab_special_tokens
    test rax, rax
    jnz .release
    mov rax, [rsp + TextFrame.special + SpmSpecialTokens.bos]
    mov [rsp + TextFrame.history], rax

    xor ebx, ebx
.length:
    cmp byte [r13 + rbx], 0
    je .reserve
    inc rbx
    jmp .length
.reserve:
    mov rdi, rbx
    call spm_tokenize_workspace_size
    test rax, rax
    js .release
    lea rdi, [rsp + TextFrame.arena]
    mov rsi, rax
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + TextFrame.vocab]
    mov rsi, r13
    mov rdx, rbx
    lea rcx, [rsp + TextFrame.history + 8]
    mov r8d, STORIES_CONTEXT - 1
    lea r9, [rsp + TextFrame.arena]
    call spm_tokenize
    test rax, rax
    js .release
    lea rbx, [rax + 1]
    lea rcx, [spm_detokenize]
    lea rdx, [spm_detokenize_continuation]
    cmp rbx, 1
    cmovne rcx, rdx
    mov [rsp + TextFrame.detokenizer], rcx
    lea rdi, [rsp + TextFrame.arena]
    call arena_destroy
    test rax, rax
    jnz .release

    ; O último ID previsto não ocupa posição adicional no cache.
    mov edx, STORIES_CONTEXT + 1
    sub rdx, rbx
    cmp r15, rdx
    cmova r15, rdx
    lea rdx, [rbx + r15 - 1]
    lea rdi, [rsp + TextFrame.session]
    lea rsi, [rsp + TextFrame.model]
    call stories_decode_init
    test rax, rax
    jnz .release
    test byte [rsp + TextFrame.options], AVX2_OPTION
    jz .check_vulkan
    lea rdi, [rsp + TextFrame.session]
    call stories_decode_enable_avx2
    test rax, rax
    jz .enable_avx2
    cmp rax, -ENOTSUP
    jne .release
    jmp .prefill
.enable_avx2:
    or byte [rsp + TextFrame.options], AVX2_ENABLED
.check_vulkan:
    test byte [rsp + TextFrame.options], VULKAN_OPTION
    jz .prefill
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [rsp + TextFrame.vulkan]
    lea rsi, [rsp + TextFrame.session]
    mov edx, [rsp + TextFrame.gpu_index]
    call stories_vulkan_enable_on_device
    test rax, rax
    jz .prefill
%endif
    ; Só a seleção explícita exige que a GPU esteja disponível na abertura.
    test byte [rsp + TextFrame.options], GPU_INDEX_OPTION
    jz .prefill
    mov rax, -ENODEV
    jmp .release
.prefill:
    lea rdi, [rsp + TextFrame.session]
    lea rsi, [rsp + TextFrame.history]
    mov rdx, rbx
    lea rcx, [rsp + TextFrame.sampler + StoriesSampler.logits]
    call stories_decode_prefill
    test rax, rax
    jnz .release
    lea rdi, [rsp + TextFrame.session]
    lea rsi, [rsp + TextFrame.history]
    lea r12, [rsi + rbx * 8]
    mov rdx, rbx
    mov rcx, r15
    mov r8, [rsp + TextFrame.special + SpmSpecialTokens.eos]
    mov r9, [rsp + TextFrame.window]
    test byte [rsp + TextFrame.options], 2
    jnz .generate_sample
    call stories_generate_greedy
    jmp .generated
.generate_sample:
    lea rax, [rsp + TextFrame.sampler]
    sub rsp, 16
    mov [rsp], rax
    call stories_generate_sample
    add rsp, 16
.generated:
    test rax, rax
    js .release
    mov r14, rax

    test byte [rsp + TextFrame.options], AVX2_OPTION
    jz .report_vulkan
    lea rsi, [avx2_fallback]
    mov edx, avx2_fallback_len
    test byte [rsp + TextFrame.options], AVX2_ENABLED
    jz .report_avx2
    lea rsi, [avx2_used]
    mov edx, avx2_used_len
.report_avx2:
    mov edi, 2
    mov eax, SYS_write
    syscall
    jmp .finish_generation
.report_vulkan:
    test byte [rsp + TextFrame.options], VULKAN_OPTION
    jz .finish_generation
%ifdef RAMVEX_WITH_VULKAN
    cmp qword [rsp + TextFrame.vulkan + StoriesVulkan.completed], 0
    je .report_fallback
    lea rsi, [vulkan_used]
    mov edx, vulkan_used_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    cmp qword [rsp + TextFrame.vulkan + StoriesVulkan.error], 0
    je .finish_generation
.report_fallback:
%endif
    lea rsi, [vulkan_fallback]
    mov edx, vulkan_fallback_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    test byte [rsp + TextFrame.options], AUTO_BACKEND_OPTION
    jz .finish_generation
%ifdef RAMVEX_WITH_VULKAN
    lea rsi, [vulkan_open_failed]
    mov edx, vulkan_open_failed_len
    lea r8, [vulkan_no_compute]
    mov ecx, vulkan_no_compute_len
    cmp qword [rsp + TextFrame.vulkan + StoriesVulkan.error], -ENODEV
    cmove rsi, r8
    cmove edx, ecx
    lea r8, [vulkan_no_driver]
    mov ecx, vulkan_no_driver_len
    cmp qword [rsp + TextFrame.vulkan + StoriesVulkan.error], VK_ERROR_INCOMPATIBLE_DRIVER
    cmove rsi, r8
    cmove edx, ecx
    lea r8, [vulkan_run_failed]
    mov ecx, vulkan_run_failed_len
    cmp qword [rsp + TextFrame.vulkan + StoriesVulkan.projection + StoriesOutputProjection.routine], 0
    cmovne rsi, r8
    cmovne edx, ecx
%else
    lea rsi, [cpu_only_build]
    mov edx, cpu_only_build_len
%endif
    mov edi, 2
    mov eax, SYS_write
    syscall
.finish_generation:
    lea rdi, [rsp + TextFrame.session]
    call stories_decode_destroy
    test rax, rax
    jnz .release
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [rsp + TextFrame.vulkan]
    call stories_vulkan_destroy
    test rax, rax
    jnz .release
%endif
    lea rdi, [rsp + TextFrame.vocab]
    mov rsi, r12
    mov rdx, r14
    xor ecx, ecx
    xor r8d, r8d
    call [rsp + TextFrame.detokenizer]
    test rax, rax
    jle .release
    mov rbx, rax
    lea rdi, [rsp + TextFrame.arena]
    mov rsi, rax
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + TextFrame.arena]
    mov rsi, rbx
    mov edx, 1
    call arena_alloc
    test rax, rax
    js .release
    mov r13, rax
    lea rdi, [rsp + TextFrame.vocab]
    mov rsi, r12
    mov rdx, r14
    mov rcx, r13
    mov r8, rbx
    call [rsp + TextFrame.detokenizer]
    test rax, rax
    jle .release
    mov rsi, r13
    mov rdx, rax
    call write_utf8
    jmp .release
.bad_vocab:
    mov rax, -EINVAL
.release:
    mov rbx, rax
    lea rdi, [rsp + TextFrame.session]
    call stories_decode_destroy
    test rbx, rbx
    cmovz rbx, rax
%ifdef RAMVEX_WITH_VULKAN
    lea rdi, [rsp + TextFrame.vulkan]
    call stories_vulkan_destroy
    test rbx, rbx
    cmovz rbx, rax
%endif
    lea rdi, [rsp + TextFrame.arena]
    call arena_destroy
    test rbx, rbx
    cmovz rbx, rax
    lea rdi, [rsp + TextFrame.vocab]
    call spm_vocab_destroy
    test rbx, rbx
    cmovz rbx, rax
    lea rdi, [rsp + TextFrame.model]
    call stories_model_unmap
    test rbx, rbx
    cmovz rbx, rax
    xor eax, eax
    test rbx, rbx
    jz .return
    cmp rbx, -ENOTSUP
    je .unsupported
    lea rsi, [bad_completion]
    mov edx, bad_completion_len
    lea r8, [bad_context]
    mov ecx, bad_context_len
    cmp rbx, -ENOSPC
    cmove rsi, r8
    cmove edx, ecx
    lea r8, [bad_gpu]
    mov ecx, bad_gpu_len
    cmp rbx, -ENODEV
    cmove rsi, r8
    cmove edx, ecx
    mov eax, SYS_write
    mov edi, 2
    syscall
    mov eax, 1
    jmp .return
.unsupported:
    call cli_unsupported_gguf
    jmp .return
.bad_arguments:
    call .show_usage
.return:
    add rsp, TEXT_FRAME_STACK_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.show_usage:
    lea rsi, [usage]
    mov edx, usage_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 2
    ret

; rsi = bytes de todas as peças geradas, rdx = tamanho. Retorna 0 ou -errno.
; Substitui bytes inválidos ou truncados e mantém caracteres entre peças.
write_utf8:
    push rbx
    push r12
    push r13
    mov rbx, rsi
    mov r12, rsi
    lea r13, [rsi + rdx]
.segment:
    cmp r12, r13
    je .last
    mov rsi, r12
    mov rdx, r13
    call utf8_scalar_width
    test eax, eax
    jz .replace
    add r12, rax
    jmp .segment
.replace:
    mov rsi, rbx
    mov rdx, r12
    sub rdx, rbx
    call cli_write_stdout
    test rax, rax
    jnz .return
    lea rsi, [replacement]
    mov edx, replacement_len
    call cli_write_stdout
    test rax, rax
    jnz .return
    inc r12
    mov rbx, r12
    jmp .segment
.last:
    mov rsi, rbx
    mov rdx, r12
    sub rdx, rbx
    call cli_write_stdout
.return:
    pop r13
    pop r12
    pop rbx
    ret
