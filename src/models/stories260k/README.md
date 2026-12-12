# Stories260K

O RAMVEX executa os pesos FP32 do GGUF publicado de Stories260K. O perfil usa cinco camadas, largura 64, oito cabeças Q em quatro grupos K/V, largura intermediária 172 e vocabulário de 512 IDs. O contexto do GGUF é de 128 posições. O arquivo usa a ordem intercalada de pares Q/K do checkpoint original. [GGUF publicado](https://huggingface.co/ggml-org/models-moved/tree/fd8b140ebdb049a0c4f23c53c05aa986ae1c8e00/tinyllamas) · [Checkpoint e layout](https://github.com/karpathy/llama2.c/blob/master/doc/stories260K.md)

## Completar um prompt de texto

Com o GGUF em `build/stories260K.gguf` e o serviço `dev` em execução, use `stories-complete` com o máximo de novos tokens e um argumento de texto UTF-8. [Preparar o GGUF](../../tokenizer/README.md)

~~~bash
docker compose exec -T dev make -s
docker compose exec -T dev /tmp/ramvex-build/ramvex stories-complete \
  build/stories260K.gguf 8 "Once upon a time"
~~~

O comando escreve exatamente `, there was a little girl` na saída padrão. A continuação preserva o espaço inicial quando o token gerado pede separação do prompt. Um prompt vazio inicia a geração a partir do BOS.

O comando lê BOS e EOS do GGUF, tokeniza o prompt e insere o BOS antes do prefill. Ele para no EOS, na quantidade máxima pedida ou no fim do contexto, conforme o que ocorrer primeiro. O EOS é excluído da saída. Um prompt que ocupa todas as 128 posições, incluindo BOS, permite uma última previsão. Prompts acima da capacidade retornam erro. A continuação é escrita em UTF-8, com substituição de bytes inválidos por `U+FFFD`. [Metadados de tokens especiais](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md#special-tokens)

Acrescente `--draft-window 8` após o prompt para habilitar [rascunhos automáticos e verificação por camada](../../speculative/README.md#geração-com-rascunho-automático).

Use `--draft-window auto` para [ajustar a janela durante o decode](../../speculative/README.md#janela-adaptativa).

Acrescente `--sample-seed 17` para [amostragem reproduzível a temperatura 1](../../speculative/README.md#amostragem-com-semente). As opções podem ser combinadas em qualquer ordem.

## Projeções com AVX2/FMA em CPU

`stories-complete --backend avx2` seleciona os kernels vetoriais para as projeções FP32 e Q8_0 de Stories260K e usa a CPU escalar se os recursos estiverem indisponíveis. O diagnóstico sai em stderr. A opção `--backend cpu` seleciona a referência escalar. Os arredondamentos podem variar entre os dois caminhos, inclusive perto de empates de logits. Use o mesmo backend para reproduzir uma sequência com a mesma semente. [Kernels e contratos](../../compute/cpu/avx2/README.md) · [Benchmark FP32](../../../benchmarks/results/matvec-avx2-2026-12-12.md) · [Benchmark Q8_0](../../../benchmarks/results/matvec-q8-avx2-2026-12-12.md)

## Projeção de logits com Q8_0

O runtime escolhe o kernel pelo tipo de `output.weight` no GGUF. `stories-generate` e `stories-verify` usam a referência escalar. No binário Vulkan, `stories-complete` tenta por padrão a projeção Q8_0 na GPU. Use `--backend cpu` para a referência escalar ou `--backend avx2` para as projeções vetoriais em CPU. [Kernel escalar](../../compute/cpu/scalar/README.md#pesos-gguf-q8_0) · [Kernel AVX2/FMA](../../compute/cpu/avx2/README.md#matriz-vetor-q8_0) · [Kernel Vulkan](../../compute/gpu/kernels/README.md#matriz-vetor-q8_0)

A matriz final de 512 × 64 ocupa 34 KiB em Q8_0, ante 128 KiB em FP32. Os demais tensores do perfil usam FP32. A ativação e os logits são FP32, e cada bloco é desquantizado em registradores a partir do mapa do GGUF. [Validação da Sprint 25](../../../docs/SPRINTS.md#sprint-25--primeira-projeção-com-pesos-q8_0)

## Projeção de logits via Vulkan

Use `build/ramvex-vulkan gpu-info --details` para listar as GPUs com fila compute e `--backend vulkan --gpu-index 1` ou `--backend auto --gpu-index 1` para selecionar o segundo dispositivo listado. A seleção explícita retorna status 1 e deixa a saída de texto vazia se a GPU não puder ser inicializada. Se a GPU falhar depois da abertura, vale o fallback descrito abaixo. É possível executar processos distintos, cada um com um índice. [Inventário Vulkan](../../compute/gpu/vulkan/README.md)

`make vulkan` compila `ramvex-vulkan` com o loader `libvulkan.so.1`. O padrão de `stories-complete` nesse binário equivale a `--backend auto`. O motor tenta a projeção final de 512 logits via Vulkan na primeira GPU com fila compute e usa a CPU escalar se a tentativa falhar. O prefill usa esse caminho na última posição. A normalização, as camadas Transformer e o cache KV rodam em CPU. [Kernel matriz-vetor Vulkan](../../compute/gpu/vulkan/README.md#matriz-vetor-fp32)

~~~bash
make build/matvec_f32.spv build/matvec_q8_0.spv build/matvec_k.spv
docker compose run --rm -T vulkan sh -ec '
  make -s vulkan VULKAN_MATVEC_SPV=build/matvec_f32.spv VULKAN_Q8_SPV=build/matvec_q8_0.spv \
    VULKAN_K_SPV=build/matvec_k.spv
  exec /tmp/ramvex-build/ramvex-vulkan stories-complete \
    build/stories260K.gguf 8 "Once upon a time"
'
~~~

O primeiro comando monta e valida os shaders com SPIRV-Tools no host. O segundo usa os mesmos shaders no serviço Vulkan. A continuação sai em stdout, e stderr informa se houve projeção Vulkan ou fallback. No modo automático, o diagnóstico diferencia driver incompatível informado pelo loader, lista sem GPU compute, falha de inicialização e falha durante a projeção. `make` também oferece o binário `ramvex` de CPU, cujo padrão é a referência escalar.

Quando Vulkan está indisponível ou a projeção falha, a sessão calcula os logits com o kernel escalar para o mesmo token. Após a primeira falha, a sessão continua em CPU. Se um timeout deixar uma submissão pendente, o contexto preserva os buffers até a destruição. Uma falha também na CPU usa o rollback do cache e mantém a saída de logits anterior.

A primeira projeção guarda a matriz final no buffer Vulkan `HOST_VISIBLE` da sessão. Enquanto a sessão usa a mesma matriz imutável, cada despacho copia 256 bytes de ativação por posição. A verificação especulativa projeta até oito posições em um despacho com uma única fence. [Medições de prefill e decode](../../../benchmarks/results/projection-vulkan-2026-12-12.md) · [Lotes FP32](../../../benchmarks/results/projection-batch-2026-12-12.md) · [Lotes Q8_0](../../../benchmarks/results/projection-q8-vulkan-2026-12-12.md)

Na ABI, `stories_vulkan_enable` recebe um `StoriesVulkan` zerado em `rdi` e uma sessão inicializada e vazia em `rsi`. A sessão toma o backend emprestado até `stories_decode_destroy`. Em seguida, `stories_vulkan_destroy` aguarda trabalho pendente e libera o contexto. As duas operações exigem posse exclusiva da sessão e do backend.

### Verificar no WSL

Execute `make vulkan` na distribuição com loader Vulkan e SPIRV-Tools disponíveis e rode `./build/ramvex-vulkan gpu-info --details` no ambiente em que a inferência vai rodar. No WSL 2, o acesso à GPU do Windows é exposto por `/dev/dxg`. O inventário do RAMVEX exige também que o loader Linux exponha uma GPU Vulkan com fila compute. Uma lista vazia junto da mensagem de CPU indica que a sessão seguiu pelo fallback. [GPU no WSL 2](https://learn.microsoft.com/en-us/windows/wsl/faq#can-i-access-the-gpu-in-wsl-2-are-there-plans-to-increase-hardware-support)

Use o Stories260K como controle com o mesmo prompt e limite de tokens. A mensagem `logits calculados via Vulkan` confirma que a GPU concluiu ao menos uma projeção. O Qwen3 precisa de suporte ao perfil GGUF antes de uma comparação por backend. [Diagnóstico de GGUF](../gguf/README.md#inspecionar-um-gguf)

## Gerar a partir de IDs

Com o GGUF em `build/stories260K.gguf` e o serviço `dev` em execução, rode o exemplo a partir do BOS `1`. [Preparar o GGUF](../../tokenizer/README.md)

~~~bash
docker compose exec -T dev make -s
docker compose exec -T dev /tmp/ramvex-build/ramvex stories-generate build/stories260K.gguf 12 1
~~~

O comando emite um ID por linha. Os 12 IDs são `403 407 261 378 432 383 286 261 376 298 315 421`. `detokenize` converte essa sequência em `Once upon a time, there was a little girl`.

O prefixo é uma sequência de IDs válidos. A quantidade solicitada determina quantos IDs serão emitidos, independentemente de EOS. O prefixo e os IDs gerados, exceto o último, precisam caber nas 128 posições.

A CLI [`stories-verify`](../../speculative/README.md) compara uma janela de candidatos com a previsão greedy e devolve os IDs aceitos e o próximo ID.

## Execução e ABI

O carregador associa 48 tensores diretamente ao mapa de somente leitura. Cada camada aplica RMSNorm, projeções Q/K/V, RoPE de base 10.000, atenção causal agrupada, projeção de saída e SwiGLU com resíduos. A normalização final precede a projeção dos 512 logits. [RoPE](https://arxiv.org/abs/2104.09864) · [Atenção agrupada](https://arxiv.org/abs/2305.13245) · [Cálculo do checkpoint original](https://github.com/karpathy/llama2.c/blob/master/run.c)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `stories_model_map_fd` | `rdi` recebe um `StoriesModel` zerado, `esi` um fd emprestado. | Valida o perfil e associa os pesos. |
| `stories_model_unmap` | `rdi` recebe o modelo. | Libera os pesos após o encerramento das sessões. |
| `stories_decode_init` | `rdi` recebe um `StoriesDecode` zerado, `rsi` o modelo e `rdx` a capacidade. | Reserva uma arena KV e uma de computação. |
| `stories_decode_prefill` | `rdi` recebe a sessão vazia, `rsi` os IDs `uint64_t`, `rdx` a quantidade e `rcx` a saída de logits. | Confere os IDs antes de processar o prefixo. Projeta somente a última posição. |
| `stories_decode_step` | `rdi` recebe a sessão, `rsi` o próximo ID de entrada e `rdx` um vetor gravável de 512 logits FP32 ou zero. | Processa o token. Com ponteiro zero, omite a projeção final. |
| `stories_decode_destroy` | `rdi` recebe a sessão. | Libera as duas arenas. Pode ser repetida após falha de liberação. |

As funções retornam `0` ou `-errno`. Os descritores exigem alinhamento de oito bytes. Os logits exigem quatro bytes de alinhamento e memória separada da sessão e do modelo. Cada sessão tem um único par K/V por token com 640 bytes para K e 640 para V, cobrindo as cinco camadas. O passo convencional confirma um par e registra a previsão greedy quando produz logits. Um erro preserva o prefixo, a previsão e a saída. Sessões independentes podem compartilhar o mesmo mapa de pesos.

## Comparar com a referência CPU

O teste externo usa Python padrão para comparar com o checkpoint FP32 original e conferir a continuação de texto contra o fluxo de geração por IDs. O `make test` usa um GGUF sintético gerado localmente. [Checkpoint publicado](https://huggingface.co/karpathy/tinyllamas/tree/0bd21da/stories260K)

~~~bash
make -s
curl -fsSL --max-filesize 2097152 -o build/stories260K-original.bin \
  https://huggingface.co/karpathy/tinyllamas/resolve/0bd21da/stories260K/stories260K.bin
printf '%s  %s\n' b0a507e7ad0f626624f17112325e66691f9076d622e1d3274d103d00299f2696 build/stories260K-original.bin | sha256sum -c
python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin
~~~

Com o binário padrão e os objetos Vulkan já compilados, acrescente `--vulkan` ao teste externo para comparar os dois caminhos com os pesos treinados. Use `make test-vulkan-stories` para conferir a CLI e o fallback com GGUF sintético.

Acrescente `--q8` para criar um GGUF temporário com `output.weight` em Q8_0 e comparar os logits com os mesmos blocos desquantizados para FP32. Combine com `--avx2` para conferir a projeção Q8_0 vetorial em CPU e com `--vulkan` para conferir os logits Q8_0 na GPU. O teste cobre sessões concorrentes, decode e rollback de rascunhos.
