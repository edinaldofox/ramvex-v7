# Qwen3 denso

`qwen3-generate` carrega um arquivo GGUF v3 com `general.architecture=qwen3` e produz a quantidade solicitada de IDs greedy, um por linha. Passe um prefixo com um ou mais IDs do vocabulário do arquivo. A geração por IDs termina na quantidade solicitada. O tokenizer BBPE e a terminação por EOS estão no roadmap.

```bash
make
./build/ramvex gguf-info /caminho/modelo.gguf
./build/ramvex qwen3-generate /caminho/modelo.gguf 4 5 7 11 13
```

O carregador confere os nomes e dimensões dos tensores e usa a tabela de embeddings para os logits quando o arquivo omite `output.weight`. O decoder calcula RMSNorm nas cabeças Q e K, RoPE com pares entre as metades de cada cabeça, atenção causal agrupada e SwiGLU. Largura do modelo, profundidade, contexto, cabeças e dimensões de projeção vêm do arquivo. Cada passo confirma o cache KV depois que todas as camadas e os logits solicitados terminam. [Arquitetura Qwen3](https://arxiv.org/html/2505.09388v1#S2)

As matrizes aceitam F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. Os vetores de normalização usam F32. O runtime mapeia os pesos em somente leitura. O perfil cobre checkpoints densos em um único GGUF, com RoPE de dimensões completas e sem escalonamento. Qwen3 MoE, outras arquiteturas, GGUF dividido, YaRN e outros tipos de peso têm cobertura pendente. [Tipos e layouts de bloco](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h)

## Projeções BF16, Q4_K e Q6_K em AVX2

```bash
./build/ramvex qwen3-generate /caminho/modelo.gguf 4 5 7 11 13 --backend avx2
```

O modo `avx2` usa CPU e vale também para o binário `ramvex-vulkan`. Ele acelera as projeções internas e os logits com matrizes BF16, Q4_K e Q6_K a partir dos pesos armazenados. Em BF16, a soma de cada linha mantém a ordem escalar. Os demais tipos usam os kernels escalares. Na ausência de AVX2 habilitado pelo sistema, a CLI avisa em stderr e roda a sessão em modo escalar. Use `--backend cpu` para obter a referência escalar. [Kernel BF16](../../compute/cpu/avx2/README.md#projeções-bf16) · [Precisão e latência de Q4_K e Q6_K](../../../benchmarks/results/matvec-k-avx2-2026-12-12.md)

## Prefill e tempo até o primeiro token

```bash
./build/ramvex qwen3-generate /caminho/modelo.gguf 1 5 7 11 13 17 --backend avx2 --timings
```

O modo padrão `--prefill batch` processa o prompt em pares. As projeções do par compartilham a leitura dos pesos. Cada posição acumula seus produtos em ordem própria e, quando calcula atenção, lê o cache até seu índice. O cache KV confirma o par depois do sucesso de todas as camadas. Um token avulso usa o passo unitário do decode. Use `--prefill serial` para medir o mesmo prompt posição a posição.

A sessão calcula logits só para a última posição do prompt. Para as demais posições, a última camada termina depois de gravar as chaves normalizadas e rotacionadas e os valores projetados. Quando o prompt termina em um par, essa camada ainda projeta K e V das duas posições juntas. A segunda posição completa a atenção e a FFN, com as projeções elegíveis na GPU quando o Vulkan está ativo. [Medições do último par do prefill](../../../benchmarks/results/qwen3-prefill-last-pair-2026-12-12.md)

`--timings` escreve três durações em nanossegundos em stderr após emitir o primeiro ID. `map_ns` inclui abrir, mapear, validar e fechar o descritor do GGUF. `setup_ns` inclui validar o prompt, reservar a sessão e inicializar o backend. `prefill_ns` vai do início do processamento do prompt até a escolha do primeiro ID. Como o GGUF é mapeado sob demanda, as primeiras leituras de páginas de pesos também podem entrar no prefill. [Medições de abertura, prefill e tempo de parede](../../../benchmarks/results/qwen3-prefill-2026-12-12.md)

## Projeções com múltiplas threads de CPU

```bash
./build/ramvex qwen3-generate /caminho/modelo.gguf 12 5 7 11 13 17 --backend avx2 --threads 6 --timings
```

`--threads N` aceita de 1 a 64 threads de CPU e inclui a thread que coordena a sessão. O padrão é uma. Os workers são criados na preparação e reutilizados durante todo o prefill e decode. As projeções com pelo menos 32.768 pesos e uma linha por thread são divididas em intervalos contíguos. Matrizes menores são executadas pela thread da sessão. Os modos escalar e AVX2 usam os mesmos intervalos, com a ordem de acumulação original de cada linha. Com Vulkan ativo, a opção se aplica às projeções feitas na CPU.

Cada worker tem pilha e temporários próprios. As ativações e os pesos são emprestados somente para leitura enquanto a projeção roda. A sessão espera todas as fatias antes de aplicar os próximos operadores ou confirmar o cache KV. O pool herda a máscara de afinidade do processo. [Resultados e afinidade do benchmark](../../../benchmarks/results/qwen3-threads-2026-12-12.md)

## Inferência integral via Vulkan

```bash
make vulkan
./build/ramvex-vulkan gpu-info --details
./build/ramvex-vulkan qwen3-generate /caminho/modelo.gguf 12 5 7 11 13 \
  --backend vulkan-only --gpu-index 0 --timings
```

`vulkan-only` exige uma GPU física elegível. Embeddings, projeções de todas as camadas, RMSNorm, RoPE, atenção, SwiGLU, cache K/V, logits e escolha greedy executam em Vulkan durante o prefill e o decode. A CPU lê os metadados, envia os pesos compactados ao buffer Vulkan, coordena a fila e imprime os IDs. Um erro de dispositivo, memória ou execução encerra o comando com status 1 e diagnóstico em stderr. IDs emitidos antes do erro permanecem em stdout. A sessão dispensa workers de CPU e processa as posições do prompt em sequência, com uma submissão por posição e sem calcular logits para as posições intermediárias.

O runtime agrupa os tensores em buffers Vulkan de pesos compactados. Matrizes que excedem `maxStorageBufferRange` são divididas em faixas de linhas completas, incluindo embeddings e a matriz de logits. A GPU escolhe a faixa do embedding a partir do ID de entrada. O cache K/V usa buffers separados. Quando uma camada inteira excede o limite, o runtime a reparte por posições consecutivas. A atenção calcula as pontuações em todas as faixas causais, normaliza o histórico inteiro e combina V em ordem crescente de posição.

Em sessões com uma faixa K/V por camada e toda a área de pontuações disponível, o despacho das pontuações dimensiona a grade pela posição atual a partir de uma capacidade de 1.024 posições ou quando a grade inteira excede o limite de grupos em X. O parâmetro muda a cada token e permite reutilizar o comando gravado. As posições que excedem o limite em X passam para Z. [Validação da Sprint 63](../../../docs/SPRINTS.md#sprint-63--grade-causal-no-qwen3-vulkan)

Cada linha de matriz, os vetores de normalização, o buffer de trabalho e o K/V de uma posição precisam caber em uma faixa do dispositivo. Se todas as pontuações da atenção excederem a faixa, o runtime reserva até 64 pontuações por cabeça e reutiliza a área. A atenção incorpora os blocos com um softmax incremental em FP32, sujeito a diferenças de arredondamento. A memória acessível à GPU e o número de alocações limitam o total de pesos e de cache. A cópia inicial dos pesos e a reserva do cache entram em `setup_ns`. A residência dos buffers em VRAM de GPU discreta depende dos tipos de memória expostos pelo driver. [Limites Vulkan](https://docs.vulkan.org/spec/latest/chapters/limits.html) · [Validação da Sprint 59](../../../docs/SPRINTS.md#sprint-59--atenção-do-qwen3-com-pontuações-limitadas)

Para vocabulários a partir de 8.192 IDs, a escolha greedy pode distribuir a busca do maior logit entre 32 grupos Vulkan. Cada grupo escreve um candidato na área de ativações já consumida, que precisa ter pelo menos 256 bytes livres. Um segundo despacho combina os candidatos e publica o menor ID em caso de empate. O decode continua com uma submissão e uma fence por token. [Validação da Sprint 62](../../../docs/SPRINTS.md#sprint-62--argmax-em-paralelo-no-qwen3-vulkan)

As projeções FP32 com pelo menos 64 linhas e até 32 colunas fazem duas linhas por grupo Vulkan quando escrevem no buffer de trabalho. Cada linha usa 16 invocações. As duas contribuições de cada invocação preservam a ordem da redução original. Quando o número de linhas de uma faixa é ímpar, a metade restante participa das barreiras sem acessar dados. [Validação da Sprint 64](../../../docs/SPRINTS.md#sprint-64--duas-linhas-por-grupo-vulkan-em-fp32)

Com pelo menos quatro camadas e 128 dimensões por cabeça, o despacho de embedding pode preparar os pares de seno e cosseno da posição. A tabela alinhada ocupa parte do vetor de logits até a última rotação de Q ou K. Quando o vetor comporta a tabela, todas as cabeças e camadas leem os mesmos pares de coeficientes. A projeção de vocabulário reutiliza essa região após as rotações. [Validação da Sprint 65](../../../docs/SPRINTS.md#sprint-65--reuso-dos-coeficientes-de-rope-no-vulkan)

Use `--weights-device-local` junto com `--backend vulkan-only` para exigir memória Vulkan `DEVICE_LOCAL` nos buffers de pesos. Um buffer de envio visível à CPU reúne cópias para várias faixas em lotes de até 16 MiB. A fence de cada lote confirma as cópias antes de reutilizar a área de envio. A área é liberada antes da alocação do cache K/V. Se a memória local ou a transferência falhar, a CLI encerra com erro. Em uma GPU integrada, a memória local pode pertencer à RAM compartilhada. [Tipos e heaps de memória Vulkan](https://docs.vulkan.org/spec/latest/chapters/memory.html) · [Validação da Sprint 61](../../../docs/SPRINTS.md#sprint-61--envio-de-pesos-vulkan-em-lotes)

## Projeções híbridas via Vulkan

```bash
make vulkan
./build/ramvex-vulkan gpu-info --details
./build/ramvex-vulkan qwen3-generate /caminho/modelo.gguf 4 5 7 11 13
./build/ramvex-vulkan qwen3-generate /caminho/modelo.gguf 4 5 7 11 13 --backend vulkan-decode
./build/ramvex-vulkan qwen3-generate /caminho/modelo.gguf 4 5 7 11 13 --backend cpu
```

No binário `ramvex-vulkan`, o modo padrão `auto` tenta usar Vulkan para `attn_output`, `ffn_gate`, `ffn_up` e `ffn_down` da última camada e para a projeção de vocabulário nos passos com logits. A projeção de vocabulário usa `output.weight` ou os embeddings compartilhados. O modo automático admite F32, F16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. Os modos `vulkan` e `vulkan-decode` também admitem projeções BF16 na GPU. Nas duas larguras BF16 medidas na Radeon, a CPU na FFN teve menor mediana até o primeiro ID com os demais despachos elegíveis em Vulkan. [Contrato do núcleo Vulkan](../../compute/gpu/vulkan/README.md#capacidades-independentes-dos-mapas) · [Medições da Sprint 51](../../../benchmarks/results/qwen3-vulkan-bf16-columns-2026-12-12.md)

Com `--backend vulkan-decode`, o prefill e o primeiro ID usam CPU. Se a geração continuar, a CLI abre as mesmas projeções de `--backend vulkan` e reaproveita o cache K/V confirmado. Uma geração de um único ID encerra antes de tentar abrir a GPU. O intervalo entre o primeiro e o segundo ID inclui a preparação dos recursos Vulkan. [Medições da Sprint 52](../../../benchmarks/results/qwen3-vulkan-decode-start-2026-12-12.md)

Em `auto`, `vulkan` e `vulkan-decode`, as projeções BF16, Q4_K e Q6_K executadas na CPU usam AVX2 quando disponível. Isso inclui o prefill em CPU e as projeções refeitas após falha do Vulkan. Com `--threads N`, a seleção de AVX2 considera também as capacidades de todos os workers. Os outros formatos e as máquinas sem AVX2 usam os kernels escalares. [Medições de BF16](../../../benchmarks/results/qwen3-bf16-avx2-2026-12-12.md) · [Medições de Q4_K e Q6_K](../../../benchmarks/results/qwen3-vulkan-avx2-2026-12-12.md)

`attn_output` recebe a concatenação das saídas de atenção, projeta para a largura do modelo e retorna o resultado para a soma residual na CPU. Quando a sessão já tem outra projeção disponível na GPU, a CLI prepara o contexto de `attn_output` após emitir o primeiro ID, se a geração continuar. Se `attn_output` for a única projeção elegível, a inicialização ocorre antes do prefill. Os pesos ficam vinculados ao contexto depois da primeira alocação. [Medições de latência e decode](../../../benchmarks/results/qwen3-attn-output-2026-12-12.md)

Quando `ffn_gate` e `ffn_up` têm o mesmo tipo e dimensões, o runtime tenta carregar as duas em um contexto compartilhado. Envia a ativação normalizada uma vez e coleta as duas saídas após um único despacho e uma fence. Matrizes com formatos diferentes ou cujo agrupamento falha na inicialização usam contextos separados. A CPU combina as saídas com SwiGLU antes de `ffn_down` e aplica a soma residual e a normalização depois. O prefixo anterior à primeira previsão, as demais projeções internas e o cache KV também rodam na CPU.

As projeções Vulkan de uma sessão usam a mesma instância, o mesmo dispositivo lógico e a mesma fila. Projeções do mesmo formato também reaproveitam o pipeline compute e seus layouts. Cada projeção mantém seus descritores, buffers, comandos e fence. A sessão serializa as chamadas à fila e aguarda o trabalho pendente antes de liberar os recursos de cada projeção, os pipelines e o dispositivo. [Sincronização da fila](https://docs.vulkan.org/refpages/latest/refpages/source/vkQueueSubmit.html) · [Ciclo de vida do pipeline](https://docs.vulkan.org/refpages/latest/refpages/source/vkDestroyPipeline.html)

Com `--backend cpu`, toda a sessão roda em CPU. Use `--gpu-index N` para escolher um índice listado em `gpu-info`. Com índice explícito, o comando retorna erro se nenhuma projeção puder ser inicializada nessa GPU. Um timeout ou outra falha local durante o despacho ou a coleta aciona o fallback em CPU para o contexto afetado. A perda do dispositivo lógico leva todas as suas projeções para a CPU. Os avisos identificam as projeções executadas em stderr. Os IDs saem em stdout. [Medições com os pipelines compartilhados](../../../benchmarks/results/qwen3-vulkan-shared-pipelines-2026-12-12.md)

Em `vulkan-decode`, a seleção da GPU ocorre depois de emitir o primeiro ID e somente quando há mais IDs a gerar. Se a inicialização falhar com `--gpu-index` explícito, a saída contém o primeiro ID e o comando termina com status 1. Com seleção implícita, a geração continua na CPU.

## Validar a execução

```bash
make test-qwen3
make test-vulkan-qwen3
```

A suíte gera um caso F32 com saída compartilhada com embeddings e outro com saída independente e pesos mistos. O script Python atua como referência externa. A inferência e o teste de sessão rodam em binários NASM. A suíte inclui uma falha de scratch após o append de KV e verifica que a repetição mantém os pares previamente confirmados.

A suíte AVX2 compara logits e componentes K/V com a sessão escalar em quatro combinações de pesos sintéticos e confere os IDs de uma geração de 12 tokens. O teste do kernel cobre linhas com padding, subnormais, entradas não finitas e overflow. Para BF16, verifica também a igualdade bit a bit nas caudas e na publicação parcial após a primeira linha inválida. [Validação da Sprint 53](../../../docs/SPRINTS.md#sprint-53--projeções-bf16-em-avx2)

A suíte Vulkan compara logits, IDs e cache KV com a CPU usando `attn_output`, as três matrizes da última FFN e a projeção de vocabulário em F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K, Q6_K e combinações desses tipos. O teste injeta timeout no contexto compartilhado e nos contextos separados, confere as contagens de despachos concluídos e cobre passos sem logits e a inicialização adiada de `attn_output`. [Validação da Sprint 50](../../../docs/SPRINTS.md#sprint-50--projeções-f16-e-bf16-em-vulkan)

A suíte integral usa os mesmos tipos e compara os logits, os componentes K/V e os IDs com a CPU. Ela exercita duas sessões concorrentes, números não finitos, um dispositivo indisponível, timeout e perda do dispositivo. Um GGUF esparso com mais de 4 GiB testa a troca de faixas com offsets de arquivo de 64 bits. [Validação da Sprint 54](../../../docs/SPRINTS.md#sprint-54--inferência-integral-do-qwen3-em-vulkan) · [Validação da Sprint 55](../../../docs/SPRINTS.md#sprint-55--pesos-do-qwen3-em-múltiplas-faixas-vulkan)

A validação externa usa o GGUF Q4_0 de 294.112 bytes com pesos aleatórios de `shibatch/random_models`. A comparação lê o mesmo arquivo na referência escalar, confere o cache e compara os IDs greedy com a referência nativa publicada. A referência nativa combina Q4_0 com ativações Q8_0, enquanto o RAMVEX mantém as ativações em F32. [GGUF e arquivos de referência publicados](https://huggingface.co/datasets/shibatch/random_models/tree/main/qwen3-random-model) · [Produto escalar Q4_0 com ativações Q8_0](https://github.com/ggml-org/llama.cpp/blob/master/ggml/src/ggml-cpu/ggml-cpu.c#L2556-L2562)

```bash
python3 tests/check_qwen3.py build/ramvex build/qwen3_session_test \
  --published /caminho/qwen3-random-model-Q4_0.gguf /caminho/gguf-native.json
python3 tests/check_qwen3.py build/ramvex-vulkan build/qwen3_session_vulkan_test \
  --published /caminho/qwen3-random-model-Q4_0.gguf /caminho/gguf-native.json
```

Os resultados cobrem o GGUF aleatório publicado e os formatos sintéticos. A validação com os pesos treinados do arquivo usado no WSL permanece pendente.
