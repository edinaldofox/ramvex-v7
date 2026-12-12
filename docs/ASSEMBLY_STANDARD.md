# Padrão Assembly
NASM ELF64, SysV AMD64 ABI: rdi,rsi,rdx,rcx,r8,r9; preservar rbx,rbp,r12–r15; alinhar stack a 16 bytes antes de call. Syscall Linux usa r10 no quarto argumento e destrói rcx/r11. Tratar retornos negativos. Vulkan structs/constantes geradas ou conferidas contra headers oficiais; loader via ABI, sem wrappers próprios em C.
CPUID e XGETBV antes de AVX2/FMA; fallback escalar; vzeroupper quando adequado. Validar dimensões, strides, alinhamento, caudas, NaN/Inf, overflow. Não usar instruções privilegiadas. Comentários de contrato por função: argumentos, retorno, clobbers, ownership, erros e thread safety.
SPIR-V: montar com spirv-as e validar com spirv-val para ambiente Vulkan selecionado. Consultar limites e features antes de usar subgroups ou tipos estreitos.
