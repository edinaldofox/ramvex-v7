bits 64
default rel

%include "gguf.inc"
%include "linux.inc"

extern gguf_map_fd, gguf_map_metadata_fd, gguf_tensor_at, gguf_unmap
global _start

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro tensor_at 1
    lea rdi, [model]
    mov esi, %1
    lea rdx, [tensor]
    call gguf_tensor_at
%endmacro

section .rodata
error: db "Falha na validação do arquivo GGUF de teste", 10
error_length equ $ - error

section .bss
alignb 8
model: resb GgufFile_size
tensor: resb GgufTensor_size
resident: resb 1

section .text
_start:
    check_eq qword [rsp], 3
    mov rax, [rsp + 24]
    xor r13d, r13d
    mov r14d, 24
    mov r15d, 336
    cmp word [rax], 'a'
    je .open
    cmp word [rax], 'q'
    je .open
    cmp word [rax], 'p'
    je .open
    mov r14d, 32
    mov r15d, 288
    cmp word [rax], 'd'
    je .open
    mov r15d, 24
    cmp word [rax], 'e'
    je .open
    mov r13, -EINVAL
    cmp word [rax], 'i'
    je .open
    mov r13, -ENOTSUP
    cmp word [rax], 'u'
    je .open
    mov r13, -EOVERFLOW
    cmp word [rax], 'o'
    je .open
    mov r13, -ENOMEM
    check_eq word [rax], 'm'

.open:
    mov rsi, [rsp + 16]
    mov edi, AT_FDCWD
    mov edx, O_CLOEXEC | O_NONBLOCK
    xor r10d, r10d
    mov eax, SYS_openat
    syscall
    test rax, rax
    js fail
    mov ebx, eax
    lea rdi, [model]
    mov esi, ebx
    mov rax, [rsp + 24]
    cmp word [rax], 'p'
    je .probe
    call gguf_map_fd
    check_eq rax, r13

    test r13, r13
    jnz .close_fd
    lea rdi, [model]
    mov esi, ebx
    call gguf_map_fd
    check_eq rax, -EBUSY
.close_fd:
    mov eax, SYS_close
    mov edi, ebx
    syscall
    check_eq rax, 0
    test r13, r13
    jnz .empty

    check_eq qword [model + GgufFile.alignment], r14
    check_eq qword [model + GgufFile.data_offset], r15
    mov r12, [model + GgufFile.base]
    cmp r15, 24
    je .empty_model
    check_eq qword [model + GgufFile.tensor_count], 2

    ; A segunda consulta percorre a primeira entrada sem perder o cursor.
    tensor_at 1
    check_eq rax, 0
    check_eq qword [tensor + GgufTensor.name_length], 6
    mov rax, [tensor + GgufTensor.name]
    check_eq dword [rax], 'seco'
    check_eq word [rax + 4], 'nd'
    check_eq dword [tensor + GgufTensor.rank], 4
    check_eq dword [tensor + GgufTensor.dtype], 1
    check_eq qword [tensor + GgufTensor.dims + 16], 2
    check_eq qword [tensor + GgufTensor.dims + 24], 1
    check_eq qword [tensor + GgufTensor.length], 4
    lea rax, [r15 + r14]
    cmp r14, 32
    je .second_offset
    add rax, r14
.second_offset:
    check_eq qword [tensor + GgufTensor.file_offset], rax
    check_eq dword [r12 + rax], 0xc0003c00

    tensor_at 0
    check_eq rax, 0
    check_eq qword [tensor + GgufTensor.name_length], 5
    mov rax, [tensor + GgufTensor.name]
    check_eq dword [rax], 'firs'
    check_eq byte [rax + 4], 't'
    check_eq dword [tensor + GgufTensor.rank], 2
    mov rax, [rsp + 24]
    cmp word [rax], 'q'
    je .quantized
    check_eq dword [tensor + GgufTensor.dtype], 0
    check_eq qword [tensor + GgufTensor.dims], 2
    check_eq qword [tensor + GgufTensor.dims + 8], 3
    check_eq qword [tensor + GgufTensor.dims + 16], 0
    check_eq qword [tensor + GgufTensor.length], 24
    check_eq qword [tensor + GgufTensor.file_offset], r15
    check_eq dword [r12 + r15], 0x3f800000
    check_eq dword [r12 + r15 + 20], 0x40c00000
    jmp .out_of_bounds
.quantized:
    check_eq dword [tensor + GgufTensor.dtype], GGUF_TENSOR_Q8_0
    check_eq qword [tensor + GgufTensor.dims], 32
    check_eq qword [tensor + GgufTensor.dims + 8], 1
    check_eq qword [tensor + GgufTensor.dims + 16], 0
    check_eq qword [tensor + GgufTensor.length], 34
    check_eq qword [tensor + GgufTensor.file_offset], r15
    check_eq word [r12 + r15], 0x3800
    check_eq byte [r12 + r15 + 33], -3
.out_of_bounds:
    tensor_at 2
    check_eq rax, -ENOENT
    check_eq qword [tensor + GgufTensor.file_offset], r15
    jmp .release
.empty_model:
    check_eq qword [model + GgufFile.tensor_count], 0
    tensor_at 0
    check_eq rax, -ENOENT

.release:
    lea rdi, [model]
    call gguf_unmap
    check_eq rax, 0
    mov eax, SYS_mincore
    mov rdi, r12
    mov esi, 1
    lea rdx, [resident]
    syscall
    check_eq rax, -ENOMEM
.empty:
    lea rdi, [model]
    mov ecx, GgufFile_size / 8
    xor eax, eax
    repe scasq
    jne fail
    tensor_at 0
    check_eq rax, -EINVAL
    lea rdi, [model]
    call gguf_unmap
    check_eq rax, 0
    xor edi, edi
    jmp exit

.probe:
    call gguf_map_metadata_fd
    check_eq rax, 0
    mov r12, [model + GgufFile.base]
    check_eq qword [model + GgufFile.data_offset], 0
    check_eq qword [model + GgufFile.tensor_count], 2
    check_eq qword [model + GgufFile.architecture_length], 5
    mov rax, [model + GgufFile.architecture]
    check_eq dword [rax], 'llam'
    mov qword [tensor + GgufTensor.file_offset], 0x1234
    tensor_at 0
    check_eq rax, -ENOTSUP
    check_eq qword [tensor + GgufTensor.file_offset], 0x1234
    lea rdi, [model]
    mov esi, ebx
    call gguf_map_fd
    check_eq rax, -EBUSY
    mov eax, SYS_close
    mov edi, ebx
    syscall
    check_eq rax, 0
    jmp .release

fail:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [error]
    mov edx, error_length
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall
