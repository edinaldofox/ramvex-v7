# Motor especulativo
Começar com greedy linear e modelos com tokenização compatível. Depois sampling exato: candidato x~q, aceitar com min(1,p(x)/q(x)); rejeição amostra distribuição normalizada max(0,p-q). Se todos aceitos, amostrar token adicional de p. Tratar EOS, limites, q=0, precisão e filtros de sampling coerentes. KV do draft e target devem refletir prefixo confirmado; token extra/correção pode exigir processamento posterior.
Árvores inspiradas em SpecExec: orçamento de nós, poda, posições e máscara de atenção ancestral; validar algoritmo de amostragem próprio antes de afirmar equivalência. Não aplicar fórmula linear indiscriminadamente a árvores.
Scheduler ajusta janela pelo ganho observado, latência e taxa de aceitação. Comparar GPU dedicada, compartilhada e CPU. Sobreposição só para tarefas independentes; draft depende do prefixo confirmado. Fallback sem especulação quando pior.

## Cache KV transacional

Abra `kv_cache_checkpoint` antes de produzir candidatos. `kv_cache_get_draft` expõe o prefixo confirmado e provisório para verificação. Feche as vistas provisórias e use `kv_cache_commit` com a quantidade inicial aceita ou `kv_cache_rollback` para descarte total. Depois do fechamento, o chamador pode anexar o par K/V da correção ou do token extra em uma chamada convencional. [Contrato do cache KV](../src/memory/core/README.md#cache-kv-de-cpu)

## Verificação greedy de Stories260K

O [verificador escalar](../src/speculative/README.md) parte da previsão do prefixo confirmado. Calcula os candidatos em um único checkpoint, usando as posições confirmadas mais as provisórias para RoPE e atenção. Cada previsão posterior compara com o candidato que segue na janela. O primeiro desvio determina a quantidade aceita. A API confirma somente esses pares e devolve a previsão que corresponde ao novo prefixo confirmado.

O rascunho termina antes do primeiro EOS apresentado. Se o EOS for a previsão do alvo, ele é devolvido como o próximo ID sem entrar no cache. Uma falha de cálculo descarta a rodada antes de publicar o resultado. A correção e o token extra também são devolvidos sem ocupar uma posição. O chamador pode consumi-los em uma chamada convencional. [Decodificação especulativa](https://arxiv.org/abs/2211.17192)

## Proposição por histórico e verificação em lote

No modo automático, o proponente busca o maior sufixo de até quatro IDs em posições anteriores no histórico confirmado e copia a continuação mais recente. A janela respeita as posições livres de cache e deixa espaço no orçamento de saída para o token corretivo ou extra. EOS encerra a geração. Se o rascunho ficar vazio ou a transação falhar e for desfeita, a previsão confirmada alimenta um passo convencional. [Busca no histórico](https://huggingface.co/docs/transformers/main/assisted_decoding#prompt-lookup-decoding)

Cada bloco de verificação reserva os pares provisórios de até oito posições. Para cada camada, executa as posições em ordem crescente e limita cada consulta de atenção à própria posição. O backend Vulkan opcional agrupa a projeção final dos logits em um despacho por bloco. Os logits retornam na ordem das posições e alimentam o argmax ou a amostragem. Se o despacho ou a coleta falhar, a sessão refaz as projeções na CPU a partir das mesmas ativações provisórias. O verificador aceita o prefixo somente após avaliar toda a janela. [ABI de Vulkan](../src/compute/gpu/vulkan/README.md#matriz-vetor-fp32) · [Medições](../benchmarks/results/projection-batch-2026-12-12.md)

## Amostragem especulativa de Stories260K

A distribuição alvo `p` vem do softmax de temperatura 1 sobre os 512 logits do prefixo confirmado. Para cada posição, o proponente pelo histórico determina um único ID. A distribuição de rascunho `q` tem massa 1 nesse ID e 0 nos demais. Uma rodada com janela vazia amostra diretamente de `p`.

Para um candidato `x` sorteado de `q`, a aceitação tem probabilidade `min(1, p(x)/q(x))`. Cada token recebe massa `min(p(x), q(x))` pelo caminho de aceitação. A rejeição ocorre com probabilidade igual à soma de `max(0, p-q)`. O sorteio residual normalizado devolve essa massa a cada token. A soma das duas contribuições é `p` em cada posição. A aceitação total dos candidatos permite sortear um token extra de `p` após o último candidato. [Algoritmo de Leviathan et al.](https://arxiv.org/html/2211.17192)

Os pesos, a aceitação e o resíduo são calculados em FP64. A exponencial escalar arredonda a zero para diferenças de logits menores que −708. O SplitMix64 fornece uniformes em `[0,1)` com 53 bits. A mesma semente reproduz a saída para o mesmo modelo, prompt, limite e janela. Alterar a janela pode mudar a sequência de sorteios usada. [SplitMix64](https://prng.di.unimi.it/splitmix64.c)

A rodada mantém as linhas de logits do rascunho em memória temporária. O commit guarda apenas candidatos aceitos antes do primeiro desvio ou EOS. A correção, o token extra e o EOS são devolvidos ao chamador. O estado da semente e os logits do novo prefixo são publicados após o commit. Uma falha faz rollback antes do passo convencional de fallback. [ABI e exemplo](../src/speculative/README.md#amostragem-com-semente)

## Janela adaptativa

A medição em CPU contabiliza candidatos entregues ao verificador e candidatos efetivamente confirmados. O modo optativo `--draft-window auto` evita avaliar um bloco quando o primeiro candidato difere do ID de maior logit do prefixo. Começa com limite um, cresce em uma posição após aceitação integral de um bloco que ocupa a janela e reduz ao comprimento aceito após rejeição parcial. Divergência no primeiro candidato, rejeição total ou falha com rollback concluído restauram o limite para um e fazem uma pausa de até quatro passos convencionais. A janela respeita o espaço para a correção ou o token extra, o contexto e EOS.

A decisão usa apenas o estado da sessão. Na amostragem, os passos convencionais usam a distribuição alvo e as rodadas verificadas usam a mesma regra de aceitação e correção residual. O relógio fica no benchmark, preservando a reprodução com a mesma semente. [Medições e reprodução](../benchmarks/results/speculation-window-2026-12-12.md)
