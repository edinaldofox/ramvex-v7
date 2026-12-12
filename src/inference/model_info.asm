bits 64
default rel

%include "gguf.inc"
%include "linux.inc"

extern gguf_map_metadata_fd, gguf_metadata_find, gguf_unmap
extern cli_map_path, cli_write_stdout, cli_write_id
global gguf_info_cli:function

INFO_VALUE_MAX equ 256
INFO_KEY_MAX equ 24

struc InfoKey
 .type: resd 1
 .length: resd 1
 .name: resb INFO_KEY_MAX
endstruc

%macro info_key 2
    %strlen %%length %1
    dd %2, %%length
    db %1
    times INFO_KEY_MAX - %%length db 0
%endmacro

section .rodata
usage: db "ramvex gguf-info <modelo.gguf>", 10
usage_len equ $ - usage
bad_info: db "Falha ao ler o cabeçalho ou os metadados do GGUF v3.", 10
bad_info_len equ $ - bad_info
count_label: db "tensor_count="
count_label_len equ $ - count_label
align 8
keys:
    info_key "general.architecture", GGUF_METADATA_STRING
    info_key "general.name", GGUF_METADATA_STRING
    info_key "general.size_label", GGUF_METADATA_STRING
    info_key "general.file_type", GGUF_METADATA_UINT32
    info_key "tokenizer.ggml.model", GGUF_METADATA_STRING
    info_key "tokenizer.ggml.pre", GGUF_METADATA_STRING
keys_end:
INFO_KEYS equ (keys_end - keys) / InfoKey_size

struc InfoFrame
 .file: resb GgufFile_size
 .metadata: resb INFO_KEYS * GgufMetadata_size
 .decimal: resb 32
 .line: resb INFO_KEY_MAX + INFO_VALUE_MAX + 8
endstruc
INFO_STACK_SIZE equ (InfoFrame_size + 15) & -16

section .text

; RDI = argv após gguf-info, RSI = quantidade. EAX = status de processo.
; Inspeciona metadados por mapa temporário de somente leitura e libera o mapa.
gguf_info_cli:
    cmp rsi, 1
    jne .usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, INFO_STACK_SIZE
    mov rsi, [rdi]
    mov rdi, rsp
    mov ecx, InfoFrame_size / 8
    xor eax, eax
    rep stosq
    lea rdi, [rsp + InfoFrame.file]
    lea rdx, [gguf_map_metadata_fd]
    call cli_map_path
    test rax, rax
    jnz .release

    lea rbx, [keys]
    lea r12, [keys_end]
    lea r13, [rsp + InfoFrame.metadata]
.read:
    lea rdi, [rsp + InfoFrame.file]
    lea rsi, [rbx + InfoKey.name]
    mov edx, [rbx + InfoKey.length]
    mov rcx, r13
    call gguf_metadata_find
    cmp rax, -ENOENT
    je .next_key
    test rax, rax
    jnz .release
    mov eax, [rbx + InfoKey.type]
    cmp rax, [r13 + GgufMetadata.type]
    jne .invalid
.next_key:
    add rbx, InfoKey_size
    add r13, GgufMetadata_size
    cmp rbx, r12
    jb .read

    lea rsi, [count_label]
    mov edx, count_label_len
    call cli_write_stdout
    test rax, rax
    jnz .release
    lea rdi, [rsp + InfoFrame.decimal]
    mov rsi, [rsp + InfoFrame.file + GgufFile.tensor_count]
    mov edx, 10
    call cli_write_id
    test rax, rax
    jnz .release

    lea rbx, [keys]
    lea r13, [rsp + InfoFrame.metadata]
    lea r15, [rsp + InfoFrame.line]
.emit:
    mov r14, [r13 + GgufMetadata.bytes]
    test r14, r14
    jz .next_field
    mov rdi, r15
    lea rsi, [rbx + InfoKey.name]
    mov ecx, [rbx + InfoKey.length]
    rep movsb
    mov al, '='
    stosb
    cmp dword [rbx + InfoKey.type], GGUF_METADATA_STRING
    je .string
    call .write_line
    test rax, rax
    jnz .release
    lea rdi, [rsp + InfoFrame.decimal]
    mov esi, [r14]
    mov edx, 10
    call cli_write_id
    jmp .printed
.string:
    mov rcx, [r14]
    cmp rcx, INFO_VALUE_MAX
    jbe .length
    mov ecx, INFO_VALUE_MAX
.length:
    lea rsi, [r14 + 8]
    test rcx, rcx
    jz .newline
.character:
    lodsb
    cmp al, 32
    jb .replace
    cmp al, 126
    jbe .copy
.replace:
    mov al, '?'
.copy:
    stosb
    dec rcx
    jnz .character
    cmp qword [r14], INFO_VALUE_MAX
    jbe .newline
    mov word [rdi], '..'
    mov byte [rdi + 2], '.'
    add rdi, 3
.newline:
    mov al, 10
    stosb
    call .write_line
.printed:
    test rax, rax
    jnz .release
.next_field:
    add rbx, InfoKey_size
    add r13, GgufMetadata_size
    cmp rbx, r12
    jb .emit
    xor eax, eax
    jmp .release
.invalid:
    mov rax, -EINVAL
.release:
    mov rbx, rax
    lea rdi, [rsp + InfoFrame.file]
    call gguf_unmap
    or rax, rbx
    jz .return
    lea rsi, [bad_info]
    mov edx, bad_info_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 1
.return:
    add rsp, INFO_STACK_SIZE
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
.write_line:
    mov rsi, r15
    mov rdx, rdi
    sub rdx, rsi
    jmp cli_write_stdout
