bits 64
default rel

%include "gguf.inc"
%include "linux.inc"

extern gguf_validate_mapping, gguf_inspect_mapping
global gguf_map_fd:function, gguf_map_metadata_fd:function, gguf_unmap:function

section .text

; rdi = GgufFile zerado, esi = fd legível. rax = 0 ou -errno.
; Adquire o mapeamento após validar o arquivo regular. O fd é emprestado
; e permanece sob posse do chamador. Exige posse exclusiva do descritor.
; Preserva os registradores não voláteis conforme SysV AMD64.
gguf_map_fd:
    lea rdx, [gguf_validate_mapping]
    jmp map_fd_impl

; Mesma ABI. Valida somente o cabeçalho e os metadados.
gguf_map_metadata_fd:
    lea rdx, [gguf_inspect_mapping]
map_fd_impl:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + GgufFile.length], 0
    jne .busy

    push rbx
    push r12
    push r13
    push r14
    sub rsp, STAT_SIZE + 8
    mov rbx, rdi
    mov r12d, esi
    mov [rsp + STAT_SIZE], rdx
    mov edi, r12d
    mov rsi, rsp
    mov eax, SYS_fstat
    syscall
    test rax, rax
    jnz .return
    mov eax, [rsp + STAT_MODE]
    and eax, S_IFMT
    cmp eax, S_IFREG
    jne .bad_file
    mov r14, [rsp + STAT_FILE_SIZE]
    cmp r14, GGUF_HEADER_SIZE
    jl .bad_file

    mov eax, SYS_mmap
    xor edi, edi
    mov rsi, r14
    mov edx, PROT_READ
    mov r10d, MAP_PRIVATE
    mov r8d, r12d
    xor r9d, r9d
    syscall
    cmp rax, -4095
    jae .return
    mov r13, rax
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r14
    call [rsp + STAT_SIZE]
    test rax, rax
    jz .return

    mov r12, rax
    mov eax, SYS_munmap
    mov rdi, r13
    mov rsi, r14
    syscall
    mov rax, r12
    jmp .return
.bad_file:
    mov rax, -EINVAL
.return:
    add rsp, STAT_SIZE + 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = GgufFile. rax = 0 ou -errno. Encerra o mapa e invalida as vistas.
; O chamador aguarda os leitores e tem posse exclusiva. Aceita arquivo fechado.
; Preserva os registradores não voláteis conforme SysV AMD64.
gguf_unmap:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    mov rsi, [rdi + GgufFile.length]
    test rsi, rsi
    jz .done
    push rdi
    mov rdi, [rdi + GgufFile.base]
    mov eax, SYS_munmap
    syscall
    pop rdi
    test rax, rax
    jnz .return
    mov [rdi + GgufFile.base], rax
    mov [rdi + GgufFile.length], rax
    mov [rdi + GgufFile.info_offset], rax
    mov [rdi + GgufFile.data_offset], rax
    mov [rdi + GgufFile.tensor_count], rax
    mov [rdi + GgufFile.alignment], rax
    mov [rdi + GgufFile.architecture], rax
    mov [rdi + GgufFile.architecture_length], rax
.done:
    xor eax, eax
.return:
    ret
.invalid:
    mov rax, -EINVAL
    ret
