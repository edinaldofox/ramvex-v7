bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "spm_vocab.inc"

extern gguf_metadata_find, arena_checkpoint, arena_alloc, arena_rollback
global spm_tokenize:function, spm_tokenize_workspace_size:function, utf8_scalar_width:function

struc SpmSymbol
 .begin: resq 1
 .end: resq 1
 .next: resq 1
 .candidate: resq 1
endstruc

struc EncodeFrame
 .scores: resq 1
 .ids: resq 1
 .normalized: resq 1
 .previous: resq 1
 .result: resq 1
endstruc

; Por byte de entrada: um símbolo, um ID e até três bytes normalizados.
SPM_INPUT_UNIT equ SpmSymbol_size + 8 + 3

section .rodata
scores_key: db "tokenizer.ggml.scores"
scores_key_len equ $ - scores_key
space_symbol: db 0xe2, 0x96, 0x81
space_symbol_len equ $ - space_symbol

section .text

; rdi = bytes de entrada. rax = bytes livres de arena suficientes ou -errno.
; Inclui margem de alinhamento após outras alocações do chamador.
spm_tokenize_workspace_size:
    mov rax, rdi
    add rax, 1
    jc .overflow
    mov ecx, SPM_INPUT_UNIT
    mul rcx
    test rdx, rdx
    jnz .overflow
    add rax, 7
    jc .overflow
    test rax, rax
    js .overflow
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = vocabulário, rsi = UTF-8, rdx = bytes, rcx = saída de IDs uint64_t,
; r8 = capacidade em IDs, r9 = arena temporária exclusiva.
; rax = quantidade ou -errno. Saída nula com capacidade zero só mede.
; O mapa e a entrada são estáveis. A saída fica fora do temporário.
; Erros preservam a saída. A função devolve o espaço da arena ao retornar.
spm_tokenize:
    test rdi, rdi
    jz .invalid
    test r9, r9
    jz .invalid
    mov rax, rdi
    or rax, rcx
    or rax, r9
    test al, 7
    jnz .invalid
    cmp qword [rdi + SpmVocab.count], 0
    je .invalid
    test rdx, rdx
    jz .output
    test rsi, rsi
    jz .invalid
    lea rax, [rsi + rdx]
    cmp rax, rsi
    jb .overflow
.output:
    test r8, r8
    jz .setup
    test rcx, rcx
    jz .invalid
    mov rax, r8
    shr rax, 61
    jnz .overflow
    lea rax, [rcx + r8 * 8]
    cmp rax, rcx
    jb .overflow
.setup:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, EncodeFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, r9
    mov r15, rcx
    mov rbp, r8
    mov rdi, r13
    call spm_tokenize_workspace_size
    test rax, rax
    js .return

    mov rdi, rbx
    call load_scores
    test rax, rax
    js .return
    mov [rsp + EncodeFrame.scores], rax
    mov rdi, rbx
    lea rsi, [space_symbol]
    mov edx, space_symbol_len
    call find_normal
    test rax, rax
    js .no_marker

    mov rdi, r14
    call arena_checkpoint
    test rax, rax
    jnz .return
    mov rdi, r13
    call spm_tokenize_workspace_size
    lea rsi, [rax - 7]
    mov rdi, r14
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .release

    ; Os símbolos e IDs usam no máximo um slot por byte original mais o prefixo.
    mov r9, rax
    lea rcx, [r13 + 1]
    imul rdx, rcx, SpmSymbol_size
    add rax, rdx
    mov [rsp + EncodeFrame.ids], rax
    lea rdi, [rax + rcx * 8]
    mov [rsp + EncodeFrame.normalized], rdi
    mov rsi, r12
    mov rdx, r13
    mov r12, r9
    call normalize
    mov rdx, rax
    mov rsi, [rsp + EncodeFrame.normalized]
    cmp rsi, rdx
    jne .build_symbols
    xor eax, eax
    jmp .release
.build_symbols:
    mov rdi, r12
    call init_symbols
    test rax, rax
    js .release
    mov r13, r12
.prime:
    mov rdi, rbx
    mov rsi, r13
    call refresh_candidate
    mov r13, [r13 + SpmSymbol.next]
    test r13, r13
    jnz .prime

.merge:
    mov rdi, [rsp + EncodeFrame.scores]
    mov rsi, r12
    ; No empate permanece o primeiro candidato na ordem do texto.
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    xor r11d, r11d
.scan:
    mov rax, [rsi + SpmSymbol.candidate]
    test rax, rax
    js .advance
    mov eax, [rdi + rax * 4]
    ; Ordena bits IEEE 754 finitos como inteiros sem depender do MXCSR.
    test eax, 0x7fffffff
    cmovz eax, r11d
    mov ecx, eax
    sar ecx, 31
    or ecx, 0x80000000
    xor eax, ecx
    cmp eax, r9d
    jbe .advance
    mov r8, rsi
    mov r9d, eax
    mov r10, rdx
.advance:
    mov rdx, rsi
    mov rsi, [rsi + SpmSymbol.next]
    test rsi, rsi
    jnz .scan
    test r8, r8
    jz .collect

    ; Só a fusão escolhida e o vizinho à esquerda ganham novas fronteiras.
    mov [rsp + EncodeFrame.previous], r10
    mov rax, [r8 + SpmSymbol.next]
    mov rdx, [rax + SpmSymbol.end]
    mov rcx, [rax + SpmSymbol.next]
    mov [r8 + SpmSymbol.end], rdx
    mov [r8 + SpmSymbol.next], rcx
    mov rdi, rbx
    mov rsi, r8
    call refresh_candidate
    mov rsi, [rsp + EncodeFrame.previous]
    test rsi, rsi
    jz .merge
    mov rdi, rbx
    call refresh_candidate
    jmp .merge

.collect:
    xor r13d, r13d
.symbol:
    mov rdi, rbx
    mov rsi, [r12 + SpmSymbol.begin]
    mov rdx, [r12 + SpmSymbol.end]
    sub rdx, rsi
    call find_normal
    test rax, rax
    js .fallback
    mov r8, [rsp + EncodeFrame.ids]
    mov [r8 + r13 * 8], rax
    inc r13
    jmp .next_symbol
.fallback:
    mov rsi, [r12 + SpmSymbol.begin]
    mov rdx, [r12 + SpmSymbol.end]
    mov rdi, rbx
.byte:
    movzx ecx, byte [rsi]
    call find_byte
    test rax, rax
    js .no_byte
    mov r8, [rsp + EncodeFrame.ids]
    mov [r8 + r13 * 8], rax
    inc r13
    inc rsi
    cmp rsi, rdx
    jb .byte
.next_symbol:
    mov r12, [r12 + SpmSymbol.next]
    test r12, r12
    jnz .symbol

    test r15, r15
    jz .measured
    cmp r13, rbp
    ja .full
    mov rsi, [rsp + EncodeFrame.ids]
    mov rdi, r15
    mov rcx, r13
    rep movsq
.measured:
    mov rax, r13
.release:
    mov [rsp + EncodeFrame.result], rax
    mov rdi, r14
    call arena_rollback
    test rax, rax
    cmovz rax, [rsp + EncodeFrame.result]
.return:
    add rsp, EncodeFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.full:
    mov rax, -ENOSPC
    jmp .release
.no_byte:
    mov rax, -ENOTSUP
    jmp .release
.no_marker:
    mov rax, -ENOTSUP
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = vocabulário. rax = vista de contagem igual à das peças ou -errno.
load_scores:
    push rbx
    sub rsp, GgufMetadata_size + 8
    mov rbx, rdi
    mov rdi, [rbx + SpmVocab.file]
    lea rsi, [scores_key]
    mov edx, scores_key_len
    mov rcx, rsp
    call gguf_metadata_find
    test rax, rax
    jnz .return
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_ARRAY
    jne .invalid
    mov rax, [rsp + GgufMetadata.bytes]
    cmp dword [rax], GGUF_METADATA_FLOAT32
    jne .invalid
    mov rdx, [rbx + SpmVocab.count]
    cmp [rax + 4], rdx
    jne .invalid
    add rax, 12
    xor ecx, ecx
.score:
    mov esi, [rax + rcx * 4]
    and esi, 0x7f800000
    cmp esi, 0x7f800000
    je .invalid
    inc rcx
    cmp rcx, rdx
    jb .score
.return:
    add rsp, GgufMetadata_size + 8
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return

; rdi = temporário, rsi = entrada, rdx = bytes. rax = fim exclusivo.
; Mantém os bytes de cada caractere e transforma sequências de espaços
; ASCII num marcador. A primeira peça recebe o marcador artificial.
normalize:
    lea r8, [rsi + rdx]
    mov r9d, 1
.next:
    cmp rsi, r8
    je .done
    mov al, [rsi]
    inc rsi
    cmp al, ' '
    je .space
    test r9d, r9d
    jz .write
    mov word [rdi], 0x96e2
    mov byte [rdi + 2], 0x81
    add rdi, 3
    xor r9d, r9d
.write:
    mov [rdi], al
    inc rdi
    jmp .next
.space:
    mov r9d, 1
    jmp .next
.done:
    mov rax, rdi
    ret

; rdi = símbolos, rsi = bytes normalizados, rdx = fim exclusivo.
; Valida cada escalar Unicode antes de publicar seu intervalo no temporário.
init_symbols:
    sub rsp, 8
.symbol:
    call utf8_scalar_width
    test eax, eax
    jz .invalid
    lea r9, [rsi + rax]
    mov [rdi + SpmSymbol.begin], rsi
    mov [rdi + SpmSymbol.end], r9
    cmp r9, rdx
    je .last
    lea rax, [rdi + SpmSymbol_size]
    mov [rdi + SpmSymbol.next], rax
    mov rdi, rax
    mov rsi, r9
    jmp .symbol
.last:
    xor eax, eax
    mov [rdi + SpmSymbol.next], rax
    add rsp, 8
    ret
.invalid:
    mov rax, -EINVAL
    add rsp, 8
    ret

; rsi = início do caractere, rdx = fim da região. Retorna 1 a 4 bytes
; para um escalar válido ou zero para um byte inicial inválido ou truncado.
; Preserva rdi, rsi e rdx.
utf8_scalar_width:
    cmp rsi, rdx
    jae .invalid
    mov al, [rsi]
    cmp al, 0x80
    jb .ascii
    cmp al, 0xc2
    jb .invalid
    mov r8d, 2
    cmp al, 0xe0
    jb .length
    inc r8d
    cmp al, 0xf0
    jb .length
    inc r8d
    cmp al, 0xf4
    ja .invalid
.length:
    lea r9, [rsi + r8]
    cmp r9, rsi
    jb .invalid
    cmp r9, rdx
    ja .invalid
    mov cl, [rsi + 1]
    cmp al, 0xe0
    jne .check_ed
    cmp cl, 0xa0
    jb .invalid
.check_ed:
    cmp al, 0xed
    jne .check_f0
    cmp cl, 0xa0
    jae .invalid
.check_f0:
    cmp al, 0xf0
    jne .check_f4
    cmp cl, 0x90
    jb .invalid
.check_f4:
    cmp al, 0xf4
    jne .tails
    cmp cl, 0x90
    jae .invalid
.tails:
    lea r10, [rsi + 1]
.tail:
    mov cl, [r10]
    and cl, 0xc0
    cmp cl, 0x80
    jne .invalid
    inc r10
    cmp r10, r9
    jb .tail
    mov eax, r8d
    ret
.ascii:
    mov eax, 1
    ret
.invalid:
    xor eax, eax
    ret

; rdi = vocabulário, rsi = símbolo esquerdo. Atualiza o ID de fusão.
refresh_candidate:
    mov rax, [rsi + SpmSymbol.next]
    mov qword [rsi + SpmSymbol.candidate], -1
    test rax, rax
    jz .done
    push rbx
    mov rbx, rsi
    mov rdx, [rax + SpmSymbol.end]
    mov rsi, [rsi + SpmSymbol.begin]
    sub rdx, rsi
    call find_normal
    mov [rbx + SpmSymbol.candidate], rax
    pop rbx
.done:
    ret

; rdi = vocabulário, rsi = bytes, rdx = comprimento. rax = ID ou -1.
find_normal:
    mov r8, [rdi + SpmVocab.arena + Arena.base]
    mov r9, [rdi + SpmVocab.count]
    mov r10, rsi
    xor eax, eax
.piece:
    cmp dword [r8 + SpmPiece.kind], SPM_TOKEN_NORMAL
    jne .advance
    cmp [r8 + SpmPiece.length], rdx
    jne .advance
    mov rcx, rdx
    mov rsi, r10
    mov rdi, [r8 + SpmPiece.bytes]
    repe cmpsb
    je .done
.advance:
    add r8, SpmPiece_size
    inc rax
    cmp rax, r9
    jb .piece
    mov rax, -1
.done:
    ret

; rdi = vocabulário, ecx = byte. rax = ID ou -1. Preserva rsi e rdx.
find_byte:
    mov r8, [rdi + SpmVocab.arena + Arena.base]
    mov r9, [rdi + SpmVocab.count]
    xor eax, eax
.piece:
    cmp dword [r8 + SpmPiece.kind], SPM_TOKEN_BYTE
    jne .advance
    cmp [r8 + SpmPiece.byte_value], ecx
    je .done
.advance:
    add r8, SpmPiece_size
    inc rax
    cmp rax, r9
    jb .piece
    mov rax, -1
.done:
    ret
