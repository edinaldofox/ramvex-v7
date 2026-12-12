# Roadmap

O trabalho de memória está organizado no [plano de sprints](SPRINTS.md).

- [-] F1 Foundation: ELF64, syscalls, CPUID, arena com bounds, testes.
- [-] F2 Laboratório: RAM/TLB, PCIe, latência, topologia e telemetria.
- [-] F3 CPU: escalar, AVX2/FMA, Q4/Q8 matvec e matmul.
- [-] F4 GPU: Vulkan discovery, buffer copy, SPIR-V compute e validação.
- [ ] F5 APME: pools, packing, DMA ring, huge pages, lifetimes e rollback.
- [ ] F6 Scheduler: DAG, custo medido, CPU/GPU e multi-GPU.
- [-] F7 Model: GGUF seguro, tokenizer, Transformer denso, KV, prefill/decode.
- [-] F8 Speculation: greedy linear, sampling exato, janela adaptativa, árvores.
- [ ] F9 Otimizações: prefetch, fusion, recompute, concorrência, compressão.
- [ ] F10 Validação: comparação llama.cpp, energia, documentação reproduzível.

## Validação da F1

- [x] [Arena de posse exclusiva](../src/memory/core/README.md) com `mmap` e `munmap`, alocação alinhada e checkpoint com commit ou rollback.
- [x] `make -j test` no host e `docker compose exec -T dev sh -ec 'make clean && make -j test'` no container passaram. A suíte verificou alinhamento até 64 KiB, limites, overflow, falha do kernel, liberação do mapeamento e integridade dos dados. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] `strace -e trace=mmap,munmap,mincore ./build/arena_test` confirmou `ENOMEM` no mapeamento acima do espaço virtual suportado e após a liberação no teste com `mincore`. Uma sondagem externa com quatro threads no host executou 800 ciclos em arenas próprias e 800 em uma arena com posse protegida por mutex. A arena depende de exclusão fornecida pelo chamador.
- [x] Sonda em Assembly com `strace -e inject=munmap:error=EINTR:when=1` confirmou que uma falha de `munmap` preserva os campos do descritor e os dados. A segunda chamada liberou o mapeamento.
- [ ] Detectar recursos da CPU com CPUID e XGETBV.

## Validação da F2

- [x] [Medir arena e `mmap` direto no Compose](../benchmarks/results/memory-arena-2026-12-11.md) com `docker compose exec -T dev taskset -c 2 make -s benchmark-memory`. Foram 20 amostras por caminho com 64 buffers de 64 KiB. O escopo medido cobre reserva, primeiro toque e reuso em CPU.

## Validação da F3

- [x] [Kernel matriz-vetor escalar FP32](../src/compute/cpu/scalar/README.md) com temporário na arena do worker. A [Sprint 2](SPRINTS.md#sprint-2--buffer-temporário-de-computação) registra os testes de resultado, falhas, reuso e concorrência.

## Validação da F4

- [x] [Enumerar a GPU e copiar buffers persistentes via Vulkan](../src/compute/gpu/vulkan/README.md) com reuso após fence. A [Sprint 5](SPRINTS.md#sprint-5--transferência-vulkan-com-buffers-persistentes) registra a execução com RADV, os limites e as falhas exercitadas.
- [ ] Executar o primeiro kernel de computação em SPIR-V e comparar com a referência escalar.

## Validação da F7

- [x] [Mapear GGUF v3 em somente leitura](../src/models/gguf/README.md) e validar os tamanhos e offsets dos tensores FP32 e FP16. A [Sprint 3](SPRINTS.md#sprint-3--mapeamento-de-pesos-gguf) registra a suíte de truncamento, a verificação de mapeamento e a leitura concorrente.
- [x] [Cache KV de CPU com crescimento por blocos](../src/memory/core/README.md#cache-kv-de-cpu). A [Sprint 4](SPRINTS.md#sprint-4--cache-kv-por-blocos) registra os testes de capacidade, integridade do prefixo e sincronização pelo chamador.
- [x] [Atenção causal escalar FP32 de uma cabeça](../src/compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) sobre o cache KV confirmado. A [Sprint 7](SPRINTS.md#sprint-7--atenção-causal-escalar-em-cpu) registra a comparação com referência sem cache.
- [x] [Primeiro bloco Transformer escalar](../src/models/dense/README.md) com projeções Q/K/V, atenção causal, RMSNorm, resíduos e feed-forward. A [Sprint 8](SPRINTS.md#sprint-8--primeiro-bloco-transformer-escalar) registra a comparação com referência e o rollback de K/V após falhas.
- [x] [Prever o primeiro próximo ID](../src/inference/README.md) com o perfil GGUF sintético `ramvex`, embeddings de token e posição e cabeça de logits. A [Sprint 9](SPRINTS.md#sprint-9--primeiro-token-a-partir-de-gguf) registra a comparação com referência, a execução concorrente e os testes do ciclo de memória.
- [ ] Reutilizar o cache KV entre passos de decode e conferir a sequência resultante com a previsão a partir do prefixo completo.
- [ ] Integrar os pesos e o tokenizer de uma família densa publicada em GGUF.

## Validação da F8

- [x] [Checkpoint, commit parcial e rollback no cache KV](SPECULATION.md#cache-kv-transacional). A [Sprint 6](SPRINTS.md#sprint-6--cache-kv-especulativo) registra a equivalência num cenário sintético greedy e os casos de borda.
- [ ] Verificar sequências greedy com a saída de um Transformer denso e, depois, implementar sampling exato.

## Ambiente de desenvolvimento

- [x] Subir o serviço de CPU com `docker compose up -d --build` e executar `docker compose exec -T dev make test`. Em 11/12/2026, o esqueleto compilou e executou com NASM 2.16.01, GNU ld 2.42 e GNU Make 4.3 em Ubuntu 24.04 x86-64. A limpeza e a recompilação no container passaram. O Make sinalizou data de modificação futura no arquivo `src/main.asm` montado do host. A validação cobre a inicialização em CPU.
