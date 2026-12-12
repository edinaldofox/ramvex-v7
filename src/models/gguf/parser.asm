bits 64
default rel

%include "gguf.inc"
%include "linux.inc"

global gguf_validate_mapping:function, gguf_tensor_at:function

struc GgufScan
 .info_offset: resq 1
 .last_end: resq 1
 .architecture: resq 1
 .architecture_length: resq 1
 .tensor: resb GgufTensor_size
endstruc

section .rodata
alignment_key: db "general.alignment"
alignment_key_length equ $ - alignment_key
architecture_key: db "general.architecture"
architecture_key_length equ $ - architecture_key
metadata_widths: db 1, 1, 2, 2, 4, 4, 4, 1, 0, 0, 8, 8, 8

section .text

; rdi = destino, rsi = início do mapa, rdx = tamanho do mapa.
; Verifica todas as regiões antes de publicar o descritor. rax = 0 ou -errno.
; Exige posse exclusiva do destino e arquivo estável. ABI SysV AMD64.
gguf_validate_mapping:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, GgufScan_size
    mov r12, rsi
    mov r13, rsi
    mov r14, rdi

    cmp rdx, GGUF_HEADER_SIZE
    jb .invalid
    add r13, rdx
    jc .overflow
    cmp dword [rsi], "GGUF"
    jne .invalid
    cmp dword [rsi + 4], GGUF_VERSION
    jne .unsupported
    mov r15, [rsi + 8]
    mov rcx, [rsi + 16]
    add rsi, GGUF_HEADER_SIZE
    mov rdx, r13
    call skip_metadata
    test rax, rax
    js .return
    mov rbx, rax
    mov [rsp + GgufScan.architecture], r8
    mov [rsp + GgufScan.architecture_length], r9

    mov rax, rsi
    sub rax, r12
    mov [rsp + GgufScan.info_offset], rax
    mov qword [rsp + GgufScan.last_end], 0
    mov rbp, r15
    test rbp, rbp
    jz .data_offset
.tensor:
    lea rdi, [rsp + GgufScan.tensor]
    mov rdx, r13
    call read_tensor
    test rax, rax
    jnz .return

    ; Com os tensores na ordem dos offsets, basta guardar o fim anterior.
    mov r8, [rsp + GgufScan.tensor + GgufTensor.file_offset]
    cmp r8, [rsp + GgufScan.last_end]
    jb .invalid
    mov rax, r8
    xor edx, edx
    div rbx
    test rdx, rdx
    jnz .invalid
    add r8, [rsp + GgufScan.tensor + GgufTensor.length]
    jc .overflow
    mov [rsp + GgufScan.last_end], r8
    dec rbp
    jnz .tensor

.data_offset:
    mov rax, rsi
    sub rax, r12
    mov r8, rax
    test r15, r15
    jz .bounds
    xor edx, edx
    div rbx
    test rdx, rdx
    jz .bounds
    mov rax, rbx
    sub rax, rdx
    add r8, rax
    jc .overflow
.bounds:
    mov rcx, r13
    sub rcx, r12
    cmp r8, rcx
    ja .invalid
    mov rax, rcx
    sub rax, r8
    cmp [rsp + GgufScan.last_end], rax
    ja .invalid

    mov [r14 + GgufFile.base], r12
    mov [r14 + GgufFile.length], rcx
    mov rax, [rsp + GgufScan.info_offset]
    mov [r14 + GgufFile.info_offset], rax
    mov [r14 + GgufFile.data_offset], r8
    mov [r14 + GgufFile.tensor_count], r15
    mov [r14 + GgufFile.alignment], rbx
    mov rax, [rsp + GgufScan.architecture]
    mov [r14 + GgufFile.architecture], rax
    mov rax, [rsp + GgufScan.architecture_length]
    mov [r14 + GgufFile.architecture_length], rax
    xor eax, eax
.return:
    add rsp, GgufScan_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return
.unsupported:
    mov rax, -ENOTSUP
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
    jmp .return

; rdi = GgufFile, rsi = índice, rdx = GgufTensor de saída.
; rax = 0 ou -errno. O nome é emprestado do mapa até gguf_unmap.
; Consultas leem o mapa e exigem saídas distintas e vida útil sincronizada.
; Preserva os registradores não voláteis conforme SysV AMD64.
gguf_tensor_at:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rdx, rdx
    jz .invalid
    test dl, 7
    jnz .invalid
    cmp qword [rdi + GgufFile.length], 0
    je .invalid
    cmp rsi, [rdi + GgufFile.tensor_count]
    jae .missing

    push rbx
    push r12
    push r13
    sub rsp, GgufTensor_size + 8
    mov rbx, rsi
    mov r12, rdx
    mov r13, rdi
    mov rax, [r13 + GgufFile.base]
    mov rsi, [r13 + GgufFile.info_offset]
    add rsi, rax
    mov rdx, [r13 + GgufFile.length]
    add rdx, rax
    mov rdi, rsp
.next:
    call read_tensor
    test rax, rax
    jnz .return
    sub rbx, 1
    jnc .next

    mov rax, [r13 + GgufFile.data_offset]
    add [rsp + GgufTensor.file_offset], rax
    mov rsi, rsp
    mov rdi, r12
    mov ecx, GgufTensor_size / 8
    rep movsq
    xor eax, eax
.return:
    add rsp, GgufTensor_size + 8
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.missing:
    mov rax, -ENOENT
    ret

; Funções internas mantêm o cursor de leitura em rsi e o fim exclusivo em rdx.
; Os registradores não voláteis são preservados. A leitura assume cursor <= fim.

; rcx = número de pares. rax = alinhamento do arquivo ou -errno.
; No sucesso r8/r9 recebem a vista de general.architecture ou zero.
skip_metadata:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rcx
    xor r13d, r13d
    xor r14d, r14d
    xor r15d, r15d
    test rbx, rbx
    jz .done
.pair:
    call read_string
    test rax, rax
    jnz .return
    test rcx, rcx
    jz .invalid
    cmp rcx, 65535
    ja .invalid
    mov r12, rdx
    sub r12, rsi
    cmp r12, 4
    jb .invalid
    mov edi, [rsi]
    add rsi, 4

    cmp rcx, alignment_key_length
    jne .check_architecture
    mov rax, [alignment_key]
    cmp [r8], rax
    jne .skip
    mov rax, [alignment_key + 8]
    cmp [r8 + 8], rax
    jne .skip
    mov al, [alignment_key + 16]
    cmp [r8 + 16], al
    jne .skip
    cmp edi, GGUF_METADATA_UINT32
    jne .invalid
    test r13, r13
    jnz .invalid
    cmp r12, 8
    jb .invalid
    mov r13d, [rsi]
    test r13d, r13d
    jz .invalid
    test r13b, 7
    jnz .invalid
    add rsi, 4
    jmp .advance
.check_architecture:
    cmp rcx, architecture_key_length
    jne .skip
    mov rax, [architecture_key]
    cmp [r8], rax
    jne .skip
    mov rax, [architecture_key + 8]
    cmp [r8 + 8], rax
    jne .skip
    mov eax, [architecture_key + 16]
    cmp [r8 + 16], eax
    jne .skip
    cmp edi, GGUF_METADATA_STRING
    jne .invalid
    test r14, r14
    jnz .invalid
    call read_string
    test rax, rax
    jnz .return
    test rcx, rcx
    jz .invalid
    mov r14, r8
    mov r15, rcx
    jmp .advance
.skip:
    mov ecx, GGUF_METADATA_MAX_DEPTH
    call skip_metadata_value
    test rax, rax
    jnz .return
.advance:
    dec rbx
    jnz .pair
.done:
    mov eax, GGUF_DEFAULT_ALIGNMENT
    test r13, r13
    cmovnz rax, r13
    mov r8, r14
    mov r9, r15
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return

; edi = tipo da entrada, ecx = orçamento de níveis para arrays.
; rax = 0 ou -errno. Strings e arrays são percorridos apenas dentro do mapa.
skip_metadata_value:
    cmp edi, GGUF_METADATA_LAST_TYPE
    ja .invalid
    cmp edi, GGUF_METADATA_STRING
    je read_string
    cmp edi, GGUF_METADATA_ARRAY
    je .array
    lea rax, [metadata_widths]
    movzx eax, byte [rax + rdi]
.consume:
    mov r8, rdx
    sub r8, rsi
    cmp rax, r8
    ja .invalid
    add rsi, rax
    xor eax, eax
    ret

.array:
    test ecx, ecx
    jz .unsupported
    mov r8, rdx
    sub r8, rsi
    cmp r8, 12
    jb .invalid
    mov edi, [rsi]
    mov r9, [rsi + 4]
    add rsi, 12
    cmp edi, GGUF_METADATA_LAST_TYPE
    ja .invalid
    cmp edi, GGUF_METADATA_STRING
    je .variable_items
    cmp edi, GGUF_METADATA_ARRAY
    je .variable_items
    lea rax, [metadata_widths]
    movzx r10d, byte [rax + rdi]
    mov rax, r9
    mov r8, rdx
    mul r10
    test rdx, rdx
    mov rdx, r8
    jnz .overflow
    jmp .consume

.variable_items:
    mov r8, rdx
    sub r8, rsi
    shr r8, 3
    cmp r9, r8
    ja .invalid
    test r9, r9
    jz .empty
    push rbx
    push r12
    push r13
    mov rbx, r9
    mov r12d, edi
    lea r13d, [rcx - 1]
.item:
    mov edi, r12d
    mov ecx, r13d
    call skip_metadata_value
    test rax, rax
    jnz .items_done
    dec rbx
    jnz .item
.items_done:
    pop r13
    pop r12
    pop rbx
    ret
.empty:
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.unsupported:
    mov rax, -ENOTSUP
    ret

; rax = 0 ou -EINVAL. No sucesso, r8 = início da string e rcx = tamanho.
read_string:
    mov rax, rdx
    sub rax, rsi
    cmp rax, 8
    jb .invalid
    mov rcx, [rsi]
    add rsi, 8
    sub rax, 8
    cmp rcx, rax
    ja .invalid
    mov r8, rsi
    add rsi, rcx
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = descritor temporário. O offset escrito é relativo à seção de dados.
; rax = 0 ou -errno. O chamador confere o intervalo completo antes de publicar.
read_tensor:
    sub rsp, 8
    call read_string
    add rsp, 8
    test rax, rax
    jnz .return
    mov r11, rdx
    test rcx, rcx
    jz .invalid
    cmp rcx, 64
    ja .invalid
    mov [rdi + GgufTensor.name], r8
    mov [rdi + GgufTensor.name_length], rcx
    mov r10, rdx
    sub r10, rsi
    cmp r10, 4
    jb .invalid
    mov ecx, [rsi]
    test ecx, ecx
    jz .invalid
    cmp ecx, GGUF_TENSOR_MAX_DIMS
    ja .invalid
    lea rax, [rcx * 8 + 16]
    cmp r10, rax
    jb .invalid
    mov [rdi + GgufTensor.rank], ecx
    mov qword [rdi + GgufTensor.dims], 0
    mov qword [rdi + GgufTensor.dims + 8], 0
    mov qword [rdi + GgufTensor.dims + 16], 0
    mov qword [rdi + GgufTensor.dims + 24], 0
    add rsi, 4
    mov eax, 1
    xor r8d, r8d
.dim:
    mov r9, [rsi + r8 * 8]
    test r9, r9
    jle .invalid
    mov [rdi + GgufTensor.dims + r8 * 8], r9
    mul r9
    test rdx, rdx
    jnz .overflow
    inc r8d
    cmp r8d, ecx
    jb .dim

    lea rsi, [rsi + rcx * 8]
    mov ecx, [rsi]
    mov r9d, 4
    cmp ecx, GGUF_TENSOR_F32
    je .bytes
    mov r9d, 2
    cmp ecx, GGUF_TENSOR_F16
    jne .unsupported
.bytes:
    mul r9
    test rdx, rdx
    jnz .overflow
    mov [rdi + GgufTensor.length], rax
    mov [rdi + GgufTensor.dtype], ecx
    mov rax, [rsi + 4]
    mov [rdi + GgufTensor.file_offset], rax
    add rsi, 12
    xor eax, eax
.restore_end:
    mov rdx, r11
.return:
    ret
.invalid:
    mov rax, -EINVAL
    jmp .restore_end
.overflow:
    mov rax, -EOVERFLOW
    jmp .restore_end
.unsupported:
    mov rax, -ENOTSUP
    jmp .restore_end
